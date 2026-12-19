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
- 电脑玩家是房主本地的 `BotBrain`（`RefCounted`，无场景树依赖），同样只拿自己的过滤视图决策，再走与真人相同的 `apply_action` 路径；不会读取其他座位的隐藏信息，也不参与语音连接。
- 断线重连使用秘密座位令牌（每名真人客户端加入时生成 32 位十六进制随机 token 并发给房主，不广播给其他玩家）。房主在 120 秒宽限期内保留座位、暂停对局与计时；同 token 重连后恢复原索引和视图。房主可手动暂停/继续；宽限期满则回大厅并移除该座位。
- **续局**：客户端 token/房间信息落盘 `user://client_session.json`（主菜单“继续上一局”冷启动回座）；房主把 seed/起始关长/座位/token/选项与按顺序的 `{player, action}` 写入 `user://host_session.json`（每个成功动作后更新），主菜单“恢复上一局”用 `NDHGameCore` 重放动作日志恢复状态。读写逻辑都在 `net.gd`（`CLIENT_SESSION_PATH`/`HOST_SESSION_PATH`、`_load_*_session`/`_save_*_session`）。恢复后其他真人进入 `_disconnected_indices` 并暂停，凭 token 重连；单人+电脑直接续局。正常结束/离开/超时清理存档。
- `Sfx`（程序合成音效）、`ProfileStore`（本地战绩/成就）、`TutorialOverlay`（9 页新手教学）、`ProfileOverlay`、`VoiceSettingsOverlay` 为独立 GDScript 模块；`DisplayOptions` 仍负责帧率/全屏。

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
│  │  ├─ net.gd                   LAN 会话、大厅、视图同步、AI 驱动、续局、房间密码/准备/踢人
│  │  ├─ bot_brain.gd             AI 决策模块（六档性格/难度、纯视图驱动）
│  │  ├─ voice.gd                 游戏内语音
│  │  ├─ voice_settings_overlay.gd 设备/麦克风自检/逐人音量弹层
│  │  ├─ display_options.gd       帧率、全屏与 F11 设置
│  │  ├─ ui_kit.gd                主题、控件、卡牌显示（15 种卡）
│  │  ├─ log_formatter.gd         游戏事件 → 中文日志
│  │  ├─ rules_reference.gd       共享规则速查/新手提示弹层
│  │  ├─ tutorial_overlay.gd      9 页可翻页新手教学
│  │  ├─ sfx.gd                   程序合成音效（无外部音频文件）
│  │  ├─ profile_store.gd         本地战绩/成就/最近对局
│  │  ├─ profile_overlay.gd       战绩与成就墙弹层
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
  - `start_game(config_json)`：配置为 `{"players": [...], "seed": 可选, "starting_sheriff": 可选, "use_royal_goods": false, "hand_size": 6, "remove_random": 0, "quick_game": false}`；`hand_size` 仅 6/7，`remove_random` 仅 0/10（也接受 bool），`quick_game` 仅接受 JSON bool 或 0/1（true 时 total_rounds=玩家数，每人只当一次关长）。
  - `apply_action(player_id, action_json)`。
  - `get_view(viewer_id)`：返回仅该玩家可见的完整界面状态与公开日志，根上带 `options:{use_royal_goods, hand_size, remove_random, quick_game}`。所有 counts 数组长度恒为 15（`legal` 是长度 4 的公开合法货物计数）；`contraband` 仅本人/终局时为长度 15 的数组，0..3 槽恒 0。
  - `get_catalog()`：静态卡牌数据，恒为 15 种；新增 `royal`、`count_as_type`、`count_as_count` 字段。
- 启用 Royal Goods 时，所有涉及数量的校验都使用 15 槽（`market.set_aside`、`load_bag.cards`、`offer.stand_goods/bag_goods`、`pay_debt.goods` 等）；8 长度数组会被核心拒绝。
- King/Queen 用“合法实体卡 + Royal 折算值”判定；`legal_count` 只算合法实体卡，`contraband_count` 含 Royal 实体卡，`goods_value` 含 Royal 面值。
- 日志包含 `game_start.options` 与 `random_remove:{event,count}`（仅数量，不泄露牌型）。
- 快速局只改变 `total_rounds`（3/4/5 人 = 3/4/5 轮）与关长轮转次数，不改变牌组/计分/平手；`game_start.options.quick_game` 与 `total_rounds` 一致。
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
  - 客户端 → 房主：`_request_join(player_name, token, password)`、`_request_rejoin(token)`、`_request_action(action)`、`_request_ready(ready)`、`_notify_voluntary_leave()`、`Voice._voice_to_server(seq, data)`。
  - 房主 → 客户端（按人发送）：`_client_lobby_state(state)`、`_client_game_started()`、`_client_view(view)`、`_client_action_error(message)`、`_client_rejoin_ok(seat)`、`_client_rejoin_failed(reason)`、`_client_kicked(reason)`。
  - 房主 → 所有客户端：`_client_force_lobby(reason)`、`_client_host_closing()`、`_client_voice_packet(speaker, seq, data)`。
- 玩家顺序：房主固定为索引 0，其他玩家按加入顺序为 1..4；规则核心中玩家索引与大厅顺序一致。
- 大厅可包含房主本地添加的电脑玩家（`is_bot: true, bot_difficulty: 0..5`，`peer_id: 0`）；总座位数仍为 3–5。真人客户端加入时的 token 只保存在房主 `_join_tokens` 中；`_client_lobby_state` 只带 `has_password: bool`、`all_humans_ready: bool` 与每个玩家的 `ready`，不包含 token 或明文密码。
- 房间密码：客户端加入时带 `password`；房主在 `_request_join` 校验，错误会以 join_failed 返回。连接中/重连使用 token，不需要密码。准备：真人 `ready=false` 入座，`set_ready` 发 `_request_ready`；房主和电脑恒 ready；`start_game` 检查 `all_humans_ready()`，否则返回“还有玩家未准备：…”。踢人：`kick_player(index)` 仅房主/仅大厅/仅真人，发 `_client_kicked` 后移除并同步大厅。
- 房主开始游戏时创建 `NDHGameCore`，随后每次状态变化后为所有玩家重新生成视图：房主本机直接读取，其他玩家各自收到自己的视图。
- 视图额外带 `bots` 布尔数组和 `net` 元数据：`{paused, pause_reason, timeout_seconds, remaining_ms, disconnected}`，用于暂停横幅、倒计时和重连 UI；倒计时在客户端本地按 `remaining_ms` 递减。
- 玩家断线：
  - 大厅内：移除玩家并同步大厅；
  - 对局中：把该座位记入 `_disconnected_indices`、自动暂停（AI 与限时都冻结）、广播带暂停元数据的视图；120 秒内同 token 重连则恢复原索引/`peer_id`、取消暂停并继续计时；宽限期满则移除该座位并返回大厅（向全部客户端发 `_client_force_lobby`）；
  - 主动离开游戏：客户端先发 `_notify_voluntary_leave`，房主立即回大厅；房主离开：先发 `_client_host_closing`，客户端回主菜单；
  - 终局后掉线：直接从大厅移除，不再等待重连。
- 房主暂停/继续：`set_host_paused()` 冻结/恢复行动限时、AI 时间表和客户端倒计时；暂停期间拒绝操作请求与本地操作，关闭出价/抵债弹窗，继续后按剩余时间恢复。
- 行动限时：`game_options.turn_timeout`（0=关闭，30/60/90/120 秒；测试可用更短值）。每次有效行动/阶段推进后重置；到期由房主遍历玩家，用 `BotBrain.decide(该玩家自己的过滤视图)` 生成合法动作并应用，避免卡局。AI 做关长时会给人类目标留几秒报价时间，再用 `bot_sheriff_offer_grace_ms` 继续。
- **续局（v1.2）**：客户端/房主各写 `user://client_session.json` 与 `user://host_session.json`。`.host` 载荷含 `seed`、`starting_sheriff`、`game_options`、座位（名字/电脑/难度/ready）、每个真人座位 token、按顺序的 `{player, action}` 日志和 `updated_at`；`restore_saved_host_session()` 以相同配置重建引擎并逐步重放动作，核对 `ok`，恢复视图/日志/轮次，其他真人先 `peer_id=0` 进入 `_disconnected_indices` 并暂停等待 token 重连；单人+电脑直接继续。`_begin_match` 显式生成 seed 与 starting_sheriff 保证重放确定性。
- **客户端冷启动续连**：`resume_saved_client_session()` 用保存的 token 连接并发送 `_request_rejoin`；首份 view 到达后置 `game_active/local_view` 并发 `resume_succeeded` + `game_started`，主菜单切换到牌桌；失败清档并发 `resume_failed/join_failed`。`main_menu.gd` 用 `has_saved_*_session/get_saved_host_summary` 显示“继续上一局/恢复上一局”按钮与摘要，忽略按钮清档。
- AI 调度：`Net._process` 每 `ai_step_delay_ms` 扫描电脑座位；行动后重置计时；没有可行动作时在等待人类或 AI 关长的一次等待周期后再次轮询。`bot_brain.gd` 的 `decide(view, my_index)` 对非当前行动者返回 `{}`，对非法/非本人视图也拒绝。难度 0..5 = 简单/普通/困难/大师/赌徒/老好人；`bot_play_harness.gd`/`test_bot_brain.gd` 用公共日志统计诚实率/袋均/报价率等行为差异。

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
- **语音设置（v1.2）**：`Voice.get_input_devices()/get_output_devices()` 枚举输入/输出设备；`set_input_device(name)`/`set_output_device(name)` 选择并持久化到 `user://voice_options.cfg`；输入设备切换会先释放 PTT、重建采集。`Voice.get_mic_level()` 返回 0..1 电平（PTT 或 `set_mic_test(true)` 本地自检驱动；自检不发送语音包）；`set_player_volume(index, 0..100)` 独立调节每位真人的播放增益（0 = -80 dB 静音，100 = 0 dB），新建播放器自动套用，`reset_player_volumes()`/`reset_voice_options()` 可恢复。`voice_settings_overlay.gd` 提供设备下拉/重扫、麦克风自检条、逐人音量滑块与恢复默认；Esc 关闭。
- 当前不支持回声消除、噪声抑制、Opus 压缩或加密。

## 界面

- 全部界面由 GDScript 在运行时构建，采用深色木质 + 羊皮纸 + 金色的统一主题（`ui_kit.gd`）。
- 三个场景：
  1. `main_menu.tscn`：昵称、端口、可选房间密码、创建/加入、续局摘要与“继续/恢复上一局/忽略”、底部“新手教学/战绩/玩法速查/设置/退出游戏”，以及隐藏的设置弹层（画面/帧率/全屏/音效）。
  2. `lobby.tscn`：玩家列表（含电脑/人类准备状态/踢人按钮）、房间地址、复制地址、规则选项（皇家货物/七张手牌/随机移除 10 张/快速局/行动限时）、电脑六档难度与添加/移除、准备按钮、开始/离开；5 人满座时自动纵向滚动。房主与电脑自动 ready，未全员准备时“开始游戏”禁用并提示待准备的真人。
  3. `game_table.tscn`：玩家席位、市场弃牌堆、阶段操作区、手牌、日志、语音面板（含“语音设置”按钮）、倒计时、规则/暂停按钮、断线重连遮罩和弹窗。
- 弹窗包括：出价、抵债、终局结算（含国王/王后奖励明细、新解锁成就、“查看战绩”）；规则速查使用 `rules_reference.gd`（`z_index=100`）。v1.2 起首次启动主菜单自动显示 `TutorialOverlay`（9 页，`user://tutorial_seen_v2`），关闭时同时写 `user://tips_seen_v1`，之后牌桌不再自动弹旧规则卡；“新手教学”可随时重看。`ProfileOverlay` 从主菜单“战绩”或终局“查看战绩”打开。自动化脚本（`--script`）不会自动弹教学。
- 牌桌顶部显示当前可选规则、行动限时倒计时、房主“暂停/继续”按钮和“规则/离开牌桌”按钮；暂停或等待重连时操作区显示原因，关闭已有弹窗并拒绝操作；客户端断线时显示重连遮罩，可返回主菜单。音效由 `Sfx.play()` 在按钮与日志新事件上触发（仅本人相关事件，避免全场噪音）；倒计时最后 10 秒每秒提示。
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
python -m SCons target=template_release -j 8
```

两种产物分别安装到 `game/bin/windows/ndh_native.windows.template_debug.x86_64.dll` 与 `...template_release.x86_64.dll`；独立导出使用 release 版，编辑器/测试默认用 debug 版。

在另一台机器上重建时，需要自行准备 Godot 4.8、Python + SCons 和 MSVC；godot-cpp（4.8 API 文件）和 nlohmann/json 已随仓库保存。

### Windows 独立导出

- 预设：`game/export_presets.cfg`；图标：`tools/app_icon.ico`（由 `app_icon.png` 生成）。
- 脚本：`tools/export.ps1`，调用 `Godot --headless --path game --export-release <preset> dist/standalone/SheriffLAN.exe`。
- 需要本机安装 Godot 4.8 Windows 导出模板（`%APPDATA%\Godot\export_templates\4.8.stable\windows_release_x86_64.exe` 等）。模板下载地址、校验与重导步骤见 `tools/export-notes.md`。
- 产物为 `dist/standalone/SheriffLAN.exe`（独立运行，不需 Godot 编辑器；release 库由 `.gdextension` 的 release 条目加载）。
- 打包脚本 `tools/package.ps1` 生成 `dist/SheriffLAN.zip`（编辑器运行时 + 项目）；独立 exe 走 `tools/export.ps1`。

### CI

- `.github/workflows/ci.yml`：Ubuntu 上编译并运行纯 C++ 规则测试；Windows 上下载 Godot 4.8 editor，运行 `tools/run_headless_tests.ps1`（GDExtension 加载、UI/规则/皇家货物/BotBrain 六档自对弈、单机/暂停/超时、3 进程网络/UI/重连/语音 RPC，以及 v1.2 的房间密码/准备/踢人、房主崩溃恢复、客户端冷启动续连、音效/教学/战绩/语音设置）。`net_v12` 多进程套件由 `game/tests/run_net_v12_tests.ps1` 编排并作为子套件接入主 runner。
- 本地也可运行同一脚本：

```powershell
pwsh -NoProfile -File tools/run_headless_tests.ps1 -GodotExe 'tools\godot\Godot_v4.8-stable_win64.exe'
```

CI 不含窗口截图和真实音频设备测试，它们属于本机运行的手工/窗口测试。

v1.2 新增测试脚本：`test_sfx.gd`、`test_profile_store.gd`、`test_tutorial_overlay.gd`、`test_voice_settings.gd`、`test_main_menu_v12.gd`、`test_resume_ui_v12.gd`、`test_net_session_store.gd`、`test_net_timeout_abort.gd`、`room_protocol_host/client.gd`、`restore_host_crash/resume.gd`、`restore_client.gd`、`resume_host.gd`、`resume_client_a/b.gd`、`resume_ui_client.gd`、`test_screenshots_v12.gd`；窗口截图脚本见 `docs/testing.md`。

## 资产与替换

- 卡图路径固定为 `game/assets/art/cards/`，基础 8 张为 `apple.png`、`cheese.png`、`bread.png`、`chicken.png`、`pepper.png`、`mead.png`、`silk.png`、`crossbow.png`；Royal Goods 7 张为 `green_apple.png`、`golden_apple.png`、`gouda_cheese.png`、`bleu_cheese.png`、`rye_bread.png`、`pumpernickel_bread.png`、`royal_rooster.png`；卡背为 `card_back.png`。卡牌索引顺序见 `ui_kit.gd` 的 `CARD_IDS`（必须与 C++ 核心一致）。
- 全部由 `tools/art/generate_cards.py` 生成，属于原创美术。
- `table_bg.png` 由生成器按 2560×1440 渲染（800×450 设计网格 × 3.2），适配 2560×1440 原生全屏；窗口下由 mipmap 过滤缩小显示。
- 如要自行替换卡图，保持文件名和 400×560 比例即可；请确保有权使用替换图片。
