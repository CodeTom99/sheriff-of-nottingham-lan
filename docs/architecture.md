# 技术架构

## 总览

```text
┌────────────────────────────── 房主进程 ──────────────────────────────┐
│  Godot 客户端界面                                                     │
│    └─ Net (GDScript autoload)                                         │
│         └─ NDHGameCore (C++ GDExtension)                              │
│              └─ ndh::Engine（纯 C++ 规则核心）                         │
│  Voice (GDScript autoload)                                            │
│    ├─ 麦克风采集 → 16 kHz PCM → 不可靠 RPC → 转发给其他客户端          │
│    └─ 接收客户端语音 → 本地播放                                       │
└───────────────────────────────────────────────────────────────────────┘
                     │ ENet（Godot 多人 API）            │
         ┌───────────┴───────────┐          ┌────────────┴───────────┐
         │ 客户端 A               │          │ 客户端 B               │
         │ 界面 + Net + Voice     │   ...    │ 界面 + Net + Voice     │
         │ 只持有自己的过滤后视图  │          │ 只持有自己的过滤后视图  │
         └───────────────────────┘          └────────────────────────┘
```

- 房主端是唯一持有完整游戏状态的地方；规则核心只以“玩家视角视图”形式向每个玩家提供信息。
- 客户端无法看到其他玩家的手牌、未公开的袋中内容和违禁品类型。
- 客户端没有规则副本，只发送操作请求；所有操作由房主核心验证。
- `DisplayOptions`（GDScript autoload）管理画面设置：帧率模式（跟随显示器/60 FPS/无上限）、全屏开关、F11 快捷键和 `user://display_options.cfg` 持久化。

## 目录

```text
仓库根目录
├─ game/                          Godot 4.8 项目
│  ├─ project.godot
│  ├─ ndh_native.gdextension
│  ├─ scenes/
│  │  ├─ main_menu.tscn
│  │  ├─ lobby.tscn
│  │  └─ game_table.tscn
│  ├─ scripts/
│  │  ├─ net.gd                   LAN 会话、大厅、视图同步
│  │  ├─ voice.gd                 游戏内语音
│  │  ├─ display_options.gd       帧率、全屏与 F11 设置
│  │  ├─ ui_kit.gd                主题、控件、卡牌显示
│  │  ├─ log_formatter.gd         游戏事件 → 中文日志
│  │  ├─ main_menu.gd
│  │  ├─ lobby.gd
│  │  └─ game_table.gd
│  ├─ tests/                      Godot 集成/截图/UI 测试脚本
│  ├─ assets/art/                 原创美术
│  └─ bin/windows/                编译好的原生扩展 DLL
├─ native/
│  ├─ src/ndh_engine.h/.cpp       纯 C++ 规则核心（不依赖 Godot）
│  ├─ src/game_core.h/.cpp        NDHGameCore GDExtension 绑定
│  ├─ src/register_types.*        扩展入口
│  ├─ src/third_party/nlohmann/   JSON 单头文件
│  ├─ tests/rules_test.cpp        C++ 规则测试
│  ├─ godot-cpp/                  godot-cpp 源（保留 Godot 4.8 API 数据；bin/gen 为构建产物）
│  ├─ custom.py                   build 选项
│  └─ SConstruct
├─ docs/
└─ tools/
```

## C++ 规则核心

- 每个动作都是 JSON：`{"type": "market" | "load_bag" | "declare" | "select_target" | "offer" | "accept_offer" | "inspect" | "pass" | "cancel_target" | "pay_debt" | "end_round", ...}`。
- 核心方法：
  - `start_game(config_json)`：配置为 `{"players": [...], "seed": 可选, "starting_sheriff": 可选, "use_royal_goods": false}`。
  - `apply_action(player_id, action_json)`。
  - `get_view(viewer_id)`：返回仅该玩家可见的完整界面状态与公开日志。
  - `get_catalog()`：静态卡牌数据。
- `get_view()` 依据观察者过滤：
  - 手牌：只有本人可见；
  - 未申报的袋子：本人可见，其他人只看得到“已装袋”；
  - 申报后：所有人看到申报的种类和数量；
  - 放行后：所有人看到合法货物和违禁品数量，但看不到违禁品种类；
  - 开袋后：所有人看到袋子内容；
  - 终局：所有货物公开。
- 控制器代码在 `native/src/game_core.cpp`，负责 JSON 字符串与 Godot `String` 互转，以及类型绑定。
- 规则核心使用 C++ 异常；`native/custom.py` 显式设置了 `disable_exceptions = False`，所以 `godot-cpp` 和扩展都使用 `/EHsc` 编译。

## 局域网协议

传输使用 Godot 4.8 自带的 ENet 高层多人 API（`ENetMultiplayerPeer`）。

- 默认端口：24567。
- 房主最多接受 4 个客户端连接（共 5 人）。
- 大厅和操作使用可靠 RPC，语音使用不可靠 RPC。
- 关键 RPC：
  - 客户端 → 房主：`_request_join(player_name)`、`_request_action(action)`、`Voice._voice_to_server(seq, data)`。
  - 房主 → 客户端（按人发送）：`_client_lobby_state(state)`、`_client_game_started()`、`_client_view(view)`、`_client_action_error(message)`。
  - 房主 → 所有客户端：`_client_force_lobby(reason)`、`_client_voice_packet(speaker, seq, data)`。
- 玩家顺序：房主固定为索引 0，其他玩家按加入顺序为 1..4；规则核心中玩家索引与大厅顺序一致。
- 房主开始游戏时创建 `NDHGameCore`，随后每次状态变化后为所有玩家重新生成视图：房主本机直接读取，其他玩家各自收到自己的视图。
- 玩家断线：
  - 大厅内：移除玩家并同步大厅；
  - 对局中：除终局结算界面外，所有剩余玩家返回大厅；
  - 房主离开：客户端回到主菜单。

完整 JSON 字段可对照 `net.gd`、`game_table.gd` 与规则核心的 `get_view()`。

## 语音

- 采样：`AudioStreamMicrophone` → `VoiceCapture` 音频总线 → `AudioEffectCapture`（0.25 秒缓冲）。
- 采集总线音量设为 -80 dB，避免麦克风声音从扬声器回放；实测音频效果仍能捕获。
- 需要项目设置 `audio/driver/enable_input=true`。
- 采集到的 32 位浮点立体声在 GDScript 里混合成单声道，用累加平均做 16 kHz 降采样，再转成 16 位有符号 PCM。
- 每 640 字节（16000 Hz 单声道 16 位下的 20 ms）作为一个语音包，通过不可靠 RPC 发出。
- 传输：
  - 客户端 → 房主；
  - 房主直接播放该客户端语音，并转发给其他客户端；
  - 房主自己的语音直接广播。
- 播放：
  - 每位其他玩家一个 `AudioStreamGenerator`，采样率 16 kHz、缓冲 0.35 秒；
  - 收到的 PCM 先进入一个短的预缓冲队列（约 60 ms 或 90 ms 延迟上限），再推入发生器；
  - 序号用于丢弃重复/迟到包；丢包时直接跳到后续包，不阻塞。
- 当前不支持逐玩家音量、回声消除、噪声抑制、Opus 压缩或加密。

## 界面

- 全部界面由 GDScript 在运行时构建，采用深色木质 + 羊皮纸 + 金色的统一主题（`ui_kit.gd`）。
- 三个场景：
  1. `main_menu.tscn`：昵称、端口、创建/加入。
  2. `lobby.tscn`：玩家列表、房间地址、复制地址、开始/离开。
  3. `game_table.tscn`：玩家席位、市场弃牌堆、阶段操作区、手牌、日志、语音面板和弹窗。
- 弹窗包括：出价、抵债、终局结算。
- 卡面使用 `res://assets/art/cards/<id>.png`；缺失时会显示文字占位卡，便于开发。
- 卡图、卡背、桌面背景和应用图标由 `ui_kit.runtime_texture()` 直接读取 PNG 文件并生成 mipmap，不依赖 Godot 的导入缓存，因此替换 PNG 后不需要重新导入项目；卡图和背景使用 `TEXTURE_FILTER_LINEAR_WITH_MIPMAPS`。
- 默认窗口为 1600×900；主菜单可选“跟随显示器（垂直同步）/60 FPS（省电）/无上限（关闭垂直同步）”，F11 在任意界面切换全屏。

## 构建

开发时使用的工具链：

- Godot 4.8 stable（仓库不包含可执行文件，请自行下载；开发机上放在 `tools/godot/Godot_v4.8-stable_win64.exe`）
- Visual Studio 2022/18 的 MSVC C++ 工具
- Python 3.12 + SCons 4.11
- godot-cpp（2026-12 的 master，仓库内保留到 4.8 API 文件；编译时会重新生成 `gen/`，不提交 `bin/`、`gen/`）

重新编译原生扩展：

```powershell
cd native
python -m SCons target=template_debug -j 8
```

产物会安装到 `game/bin/windows/ndh_native.windows.template_debug.x86_64.dll`。

在另一台机器上重建时，需要自行准备 Godot 4.8、Python + SCons 和 MSVC；godot-cpp（4.8 API 文件）和 nlohmann/json 已随仓库保存。

## 资产与替换

- 卡图路径固定为 `game/assets/art/cards/`，文件名为 `apple.png`、`cheese.png`、`bread.png`、`chicken.png`、`pepper.png`、`mead.png`、`silk.png`、`crossbow.png`，卡背为 `card_back.png`。
- 全部由 `tools/art/generate_cards.py` 生成，属于原创美术。
- `table_bg.png` 由生成器按 2560×1440 渲染（800×450 设计网格 × 3.2），适配 2560×1440 原生全屏；窗口下由 mipmap 过滤缩小显示。
- 如要自行替换卡图，保持文件名和 400×560 比例即可；请确保有权使用替换图片。
