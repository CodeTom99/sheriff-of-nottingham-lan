# 诺丁汉警长 · 私人局域网版

[![CI](https://github.com/CodeTom99/sheriff-of-nottingham-lan/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/CodeTom99/sheriff-of-nottingham-lan/actions/workflows/ci.yml)

> **非官方、非商业的同人实现。**
>
> 本项目不包含、未使用《Sheriff of Nottingham》的官方卡图、Logo 或规则文本；卡面、界面和代码均为本项目自制。
> 仓库公开供查看和下载；游戏仅供朋友间游玩，请勿商用或上架。原桌游的版权归其权利人所有。

**GitHub 仓库**：<https://github.com/CodeTom99/sheriff-of-nottingham-lan>

**可玩版下载**：[最新 Release](https://github.com/CodeTom99/sheriff-of-nottingham-lan/releases/latest)

- `SheriffLAN-Standalone-win64.zip`：Windows 独立版，解压后双击 `SheriffLAN.exe` 即可，不需要 Godot 或安装程序；
- `SheriffLAN.zip`：完整包（Godot 4.8 运行时 + 项目），解压后双击 `启动游戏.bat`。

这是一个支持 **3–5 人局域网联机 / 电脑玩家 / 单机混编** 和 **游戏内语音** 的私人桌游数字版。房主运行权威规则核心，其他玩家只需输入房主的局域网 IP 和端口加入。

当前版本实现完整基础流程（市场换牌、装袋、申报、关长检查、贿赂、罚款与赔偿、货物抵债、国王/王后奖励与终局），并新增：

- **AI 电脑玩家 + 单人模式**：大厅可添加 1–4 个电脑玩家（简单/普通/困难），3–5 个座位可任意混编；房主 + 2 个电脑即可单机开局。电脑在房主本地运行，只使用各自过滤后的视图，不读取其他玩家的手牌或袋中内容。
- **可选规则**：Royal Goods（7 种 12 张原创皇家货物卡）、七张手牌、开局随机移除 10 张；可在房主大厅组合启用。另提供数字版行动限时（30/60/90/120 秒）。
- **断线重连 / 超时 / 暂停**：对局中掉线自动暂停最多 60 秒；同一客户端进程在断网恢复后自动回到原座位、原手牌和原视图；房主可随时手动暂停/继续；行动限时到期由 AI 根据该玩家自己的视图自动行动。
- **规则速查 / 新手提示**：主菜单“玩法速查”、牌桌右上角“规则”随时打开可滚动规则卡；首次进入牌桌会自动弹出一次（可选规则会按本局配置显示）。
- **Windows 独立导出 & CI**：`SheriffLAN.exe` 独立版；GitHub Actions 跑 C++ 规则测试与 19 项无界面回归（含 3 进程网络/UI、重连、语音中继、AI 自对弈）。

## 截图

| 主菜单 | 大厅：5 席 / 电脑 / 规则选项 |
|---|---|
| ![主菜单](docs/images/main_menu.png) | ![大厅](docs/images/lobby_options.png) |
| 牌桌：基础规则 | 牌桌：Royal Goods + 七张手牌 |
| ![牌桌](docs/images/table_market.png) | ![Royal Goods 牌桌](docs/images/table_royal.png) |
| 规则速查 / 新手提示 | 正式报价（Royal Goods） |
| ![规则速查](docs/images/rules_reference.png) | ![Royal 报价](docs/images/table_offer_royal.png) |
| 终局结算 | Royal Goods 抵债 |
| ![终局](docs/images/game_over.png) | ![Royal 抵债](docs/images/payment_modal_royal.png) |

更多基础截图见 `docs/images/`（基础报价 `table_offer.png`、基础抵债 `payment_modal.png`）。

## 快速开始

### 方式 A：独立版（推荐，不需要 Godot）

1. 前往 [Releases](https://github.com/CodeTom99/sheriff-of-nottingham-lan/releases/latest) 下载 `SheriffLAN-Standalone-win64.zip`，解压到同一个文件夹。
2. 保留 `SheriffLAN.exe` 同目录下的 `ndh_native.windows.template_release.x86_64.dll`（原生规则模块），不要只单独复制 exe。
3. 双击 `SheriffLAN.exe`。
4. 一个人点“创建房间”，把大厅显示的 `IP:端口` 告诉朋友；朋友输入相同端口和房主 IP，点“加入房间”。
5. 3–5 席到齐（可以包含电脑）后，房主点“开始游戏”。

> 房主第一次创建房间时，Windows 防火墙可能弹窗，请允许“专用网络”。不需要 Steam，不需要连外网，不需要安装 Godot。

### 方式 B：完整 ZIP

下载 `SheriffLAN.zip`，解压后双击 `启动游戏.bat`；包内包含 Godot 4.8 运行时和项目文件。

### 从源码运行

1. 准备 Godot 4.8 标准版（Windows x64）。仓库不包含 Godot 可执行文件，请从 [godotengine.org](https://godotengine.org/download) 获取。
2. 在仓库根目录运行（把路径换成你的 Godot 4.8 可执行文件）：

```powershell
& '<Godot 4.8 路径>\Godot_v4.8-stable_win64.exe' --path '.\game'
```

原生规则扩展已编译在 `game/bin/windows/`（debug + release 两个 DLL），无需重新编译即可运行；重建方法见 [docs/architecture.md](docs/architecture.md)。

## 单人 / 电脑玩家

- 大厅进入后，在“电脑玩家”一行选难度（简单 / 普通 / 困难），点“添加电脑玩家”。总座位数（真人 + 电脑）为 3–5；最多 5 席。
- **单人模式**：房主 + 2–4 个电脑玩家，直接点“开始游戏”；电脑由房主本地运行。
- 电脑只拿自己的过滤视图做决定，不能读取对手手牌/袋中隐藏内容；使用与真人相同的 `apply_action` 校验路径，因此不会作弊。
- 房主可移除电脑或更换难度后重新添加；对局开始后不能改设置。电脑不参与语音，也不会占用真人连接数。

## 可选规则（大厅由房主设置）

- **皇家货物 Royal Goods**：加入 7 种 12 张原创皇家货物卡，全部属于违禁品（不能申报）。终局时按卡面“计为”折算成对应合法货物，参与国王/王后争夺；实体卡计入违禁品张数（平手第二级），**不计入**合法货物张数（平手第一级）。
  - 青苹果 4/3，计为 2 苹果；金苹果 6/4，计为 3 苹果；古达奶酪 6/4，计为 2 奶酪；蓝纹奶酪 9/5，计为 3 奶酪；黑麦面包 6/4，计为 2 面包；裸麦面包 9/5，计为 3 面包；皇家公鸡 8/4，计为 2 鸡肉。
  - 3 人局移除 6 张 Royal Goods（牌组 162 张）；4–5 人局加入全部 12 张（216 张）。
- **七张手牌**：起手/补牌上限改为 7；市场阶段仍最多弃 5 张。
- **随机移除 10 张**：洗牌后发牌前随机拿走 10 张，不公开牌型，只记录数量；可单独或与 Royal Goods 同时启用。
- **行动限时**：关闭 / 30 / 60 / 90 / 120 秒。每次有效行动或阶段推进后重置；到期由房主用该玩家自己的过滤视图调用 AI 自动行动；暂停或等待重连时冻结。它是数字版防挂机选项，不严格等同于“每袋 1 分钟”的官方检查时限。

完整规则、Royal 数值表与实现差异见 [docs/game-rules.md](docs/game-rules.md)。

## 断线重连、暂停与超时

- **房主暂停**：牌桌顶部有“暂停游戏 / 继续游戏”。暂停期间双方都无法操作、弹窗关闭、AI 与限时冻结，客户端显示暂停原因。
- **断线自动暂停**：对局中真人客户端掉线后，房主保留其座位并自动暂停（最多 60 秒）；其他玩家看到“等待 X 重连…”及冻结的倒计时。房主不能在不处理该席位的情况下继续。
- **自动重连**：同一客户端进程检测到连接断开后会持续重试（遮罩显示“连接断开 / 正在尝试重连…”）。网络恢复且仍在 60 秒内，会回到原座位索引、原手牌/袋/金币视图，并取消暂停继续游戏。队列中的操作不会被客户端偷偷补发。
- **重连超时**：60 秒内未回来，房主移除该座位并带所有人回大厅；客户端重连失败后回主菜单。主动点“离开牌桌”会立刻通知房主回大厅，不等待 60 秒。
- **限制**：座位重连令牌只存在客户端进程内存中；关闭游戏/杀进程后重启会丢掉令牌，不能自动坐回原座位（只能等回大厅后重新加入）。房主重启/崩溃也无法恢复对局。当前不支持对局中途新玩家加入。
- **行动限时**：可在大厅设置；到期的自动行动由 BotBrain 生成，使用该玩家自己的过滤视图。它在房主暂停/重连暂停期间不会触发。

## 规则速查与新手提示

- 主菜单右下角“玩法速查”和牌桌右上角“规则”都会打开可滚动的规则卡，包含：五阶段、检查结果、贿赂/报价、金币不足、终局计分、可选规则数值（Royal Goods 折算表）和操作提示；会按本局启用的规则动态显示。
- 首次进入牌桌（用户目录尚无 `tips_seen_v1`）会自动弹出该规则卡；正常点击关闭后不再自动弹。使用 `--script` 的自动化测试不自动弹。
- 牌桌顶部还会显示本局启用的可选规则标签与行动限时倒计时。

## 语音

- 牌桌右下角有“按住说话 (V)”按钮，也可以直接按住键盘 **V** 说话，松开停止发送。
- “静音自己”：对方听不到你的麦克风；“关闭收听”：你不再播放其他人的语音。
- 语音使用 16 kHz 单声道 PCM，经 ENet 不可靠 RPC 发送，由房主转发给其他真人玩家；电脑玩家不参与语音。语音只在牌桌内启用。
- 语音为局域网明文传输，假设玩家之间彼此信任；不是为公网设计的语音系统。建议戴耳机、使用按键说话。

## 玩法与操作速查

### 设定

- 每人初始 50 金币。
- 3 人局每人当 3 次关长，共 9 轮；4 人局共 8 轮；5 人局共 10 轮。
- 3 人局移除全部面包、4 张胡椒、5 张蜜酒、3 张丝绸（启用 Royal 时另移除 6 张 Royal Goods）。
- 数字版随机决定起始关长。
- 默认每人 6 张手牌（可选 7 张）；牌堆顶的两个弃牌堆各翻开 5 张。

### 一局流程

1. **市场阶段**：商人按顺序换牌。点击手牌选择 0–5 张弃掉，再决定从左右弃牌堆各拿几张，剩余从牌堆补。鼠标悬停弃牌堆可看整堆顺序。
2. **装袋阶段**：所有商人同时选择 1–5 张手牌装袋并封袋。
3. **申报阶段**：从关长左边开始，每位商人申报一种合法货物，数量必须等于袋中卡片数；种类可以撒谎。
4. **检查阶段**：关长逐袋处理：直接放行；让商人正式出价后接受贿赂放行，或拒绝并开袋；也可以不谈判直接开袋。
5. **本轮结束**：关长结束本轮，所有人补牌到手牌上限（6 或 7 张），关长标记传给左边玩家。

### 检查结果

- **放行未检查**：合法货物公开进入货架；违禁品/皇家货物隐藏，只公开数量。
- **检查且完全属实**：关长按每张合法货物的罚款值向商人赔钱。
- **检查且申报不实**：与申报相符的合法货物保留；其余全部没收，商人按被没收货物各自的罚款值交罚款。

### 正式报价

点击“出价 / 修改报价”可以提交金币、货架上的合法/违禁/皇家货物、承诺袋中货物（可虚报，但总数不能超过申报数量；只实际支付袋中存在的承诺货物）。正式报价公开显示；未来口头承诺由玩家在语音里自行约定，游戏不强制执行。

### 金币不足时

1. 先交出全部金币；
2. 合法货物总价值足够时，只能交合法货物，价值达到欠款即可（不找零）；
3. 合法货物不足时，必须交出全部合法货物，再用违禁品（含皇家货物）补足；
4. 全部货物仍不足时，交出全部后剩余债务免除。交出的货物进入收款人货架并参与后续计分。

### 计分

- 最终得分 = 金币 + 货架上全部货物面值 + 国王/王后奖励。
- 苹果：国王 20 / 王后 10；奶酪：15 / 10；面包：15 / 10；鸡肉：10 / 5。
- 启用 Royal Goods 时，一种合法货物的“送达数量”= 实物合法卡 + 皇家货物按“计为”折算的数量（Royal 实体卡不算合法货物张数，但算违禁品张数）。
- 某种货物最多者当国王，第二多者当王后；国王并列时合并国王+王后奖金由并列者平分（向下取整）且不再发王后奖；王后并列时平分王后奖。只有一名玩家持有时只发国王奖。
- 总分相同：合法货物数量多者胜；仍相同：违禁品数量多者胜。

更完整规则见 [docs/game-rules.md](docs/game-rules.md)。

## 替换卡图

卡图在 `game/assets/art/cards/`，共 15 种货物 + 卡背：

```text
apple.png  cheese.png  bread.png  chicken.png  pepper.png  mead.png  silk.png  crossbow.png
green_apple.png  golden_apple.png  gouda_cheese.png  bleu_cheese.png
rye_bread.png  pumpernickel_bread.png  royal_rooster.png
card_back.png
```

另有桌面背景 `game/assets/art/table_bg.png`、应用图标 `game/assets/art/app_icon.png`。卡图在运行时直接读取 PNG，不依赖 Godot 导入缓存；覆盖同名 PNG 即生效。请只使用你有权使用的图片；官方素材不在本项目许可范围内。

## 画质、帧率与同机多开

- 默认窗口 1600×900；**F11** 或主菜单“全屏 F11”切到显示器原生分辨率。背景按 2560×1440 渲染，卡图/背景启用 mipmap。
- 主菜单“画面 / 帧率”：**跟随显示器（垂直同步）**（默认）、**60 FPS（省电）**、**无上限**（关闭垂直同步）。此前本机（2560×1440@165Hz）实测 follow 165 FPS、60 模式 60 FPS、无上限约 6175 FPS。
- 三窗口空闲约 267–287 MB/窗口；静置与连续对局后静态内存稳定、无泄漏迹象。
- 同机多开时只有当前行动窗口能操作，其他窗口显示“等待…”。设置保存在用户目录 `display_options.cfg`。
- 更多实测与脚本见 [docs/testing.md](docs/testing.md)。

## 当前限制

- 未实现 Promo 牌；Royal Goods 只实现 7 种 12 张的常见可选牌组。
- 没有观战、准备/踢真人、逐玩家音量/静音或中途加入；房主可移除电脑玩家、玩家可主动离开。
- 断线重连的令牌只在客户端进程内存中；关掉/重启客户端或房主崩溃后不能恢复原对局。对局中掉线只保留 60 秒。当前不支持“房主掉线后换房主”。
- 行动限时是通用数字版计时 + AI 自动行动，不等同于官方逐袋 1 分钟检查时限；AI 是三档启发式策略，不是强 AI。
- 真实双机 + 真实麦克风听感仍需人工按 [docs/two-machine-test.md](docs/two-machine-test.md) 验证；自动化只覆盖回环 3 进程真实 ENet 协议与合成语音包转发。
- 仓库未附 LICENSE 文件；默认保留所有权利，仅用于朋友间私人游玩，请勿商用或上架。第三方组件许可证见下。
- 目前只提供 Windows x64 运行方式；未打包 Linux/macOS。
- 美术为本项目原创绘制（Illuminated Merchant's Ledger 风格），不是官方素材。

## 目录结构

```text
仓库根目录
├─ .github/workflows/ci.yml   GitHub Actions：C++ 规则 + Windows 无界面回归
├─ game/                      Godot 4.8 工程（脚本、场景、卡图、原生 DLL、导出预设）
│  ├─ scripts/               net.gd / bot_brain.gd / rules_reference.gd / …
│  ├─ tests/                 UI、AI 自对弈、单机、超时、重连、网络/语音端到端
│  └─ export_presets.cfg
├─ native/                    C++ 规则引擎、GDExtension、godot-cpp、C++ 测试
├─ docs/                      规则、架构、测试、双机验收、美术说明、截图
├─ tools/
│  ├─ art/generate_cards.py  15 张卡 + 卡背/背景/图标生成器
│  ├─ run_headless_tests.ps1 一键无界面回归
│  ├─ export.ps1             独立 exe 导出（Release/Debug）
│  ├─ export-notes.md        模板/导出/验证/限制
│  ├─ app_icon.ico
│  └─ package.ps1            完整 ZIP 打包
├─ README.md
└─ THIRD_PARTY_NOTICES.md
```

未提交的本地内容：`tools/godot/`（Godot 运行时）、`dist/`（打包/导出产物，放在 Release）、日志、截图缓存、`.godot/` 编辑器缓存（只保留扩展注册用文件）以及由 Godot 自动生成的 `.uid`/`.import`。

## 开发与测试

- 规则核心在 `native/src/ndh_engine.cpp`，纯 C++、不依赖 Godot，可单独 g++ 编译测试。
- Godot 只通过 `NDHGameCore` 的 JSON 接口交互：`start_game`、`apply_action`、`get_view`、`get_catalog`。视图/数组形状说明见 [docs/architecture.md](docs/architecture.md)。
- 一键无界面回归（本机 19 项，约 2 分钟）：

```powershell
pwsh -NoProfile -File tools/run_headless_tests.ps1 -GodotExe 'tools\godot\Godot_v4.8-stable_win64.exe'
```

- 2026-12-19 本机验证：C++ 规则测试 **6656 checks / 0 failures**；无界面回归 **19 项全过、0 失败（103.0 s）**（含 42 局 BotBrain 自对弈、Royal+七张+随机移除 10 张、单人 9 轮 E2E、暂停/超时、3 进程网络/UI、断线重连、语音 RPC 中继）；窗口截图 13 张；独立 Release exe 已由 `tools/export.ps1` 导出并验证：无界面启动正常，窗口 UIA 走通“创建房间 → 全可选规则 → 添加 2 个电脑 → 牌桌（121 张）”，GDExtension release DLL 已加载。独立版必须把 exe 与同目录的 `ndh_native.windows.template_release.x86_64.dll` 一起分发。
- 测试细节、截图脚本、语音硬件测试与 CI 说明见 [docs/testing.md](docs/testing.md)。
- 双机/真实麦克风验收清单见 [docs/two-machine-test.md](docs/two-machine-test.md)。
- 美术说明见 [docs/art-notes.md](docs/art-notes.md)；导出说明见 [tools/export-notes.md](tools/export-notes.md)。
- 完整版本记录见 [CHANGELOG.md](CHANGELOG.md)。

## 第三方组件

- [Godot Engine 4.8](https://godotengine.org/)（MIT）
- [godot-cpp](https://github.com/godotengine/godot-cpp)（MIT）
- [nlohmann/json 3.12.0](https://github.com/nlohmann/json)（MIT，单头文件）

Godot 引擎自带其许可证；规则和代码为本项目编写。卡面图片为本项目通过 `tools/art/generate_cards.py` 生成的原创图像，未使用官方素材。
