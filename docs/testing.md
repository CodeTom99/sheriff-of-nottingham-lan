# 测试说明

本项目测试分五层：

1. 纯 C++ 规则测试；
2. Godot 原生扩展加载测试；
3. 无界面 GDScript / UI / AI / 多人 / 续局测试；
4. 窗口截图与真实音频设备初始化测试；
5. GitHub Actions CI 与本机 Windows 独立导出验证。

> 命令中的 Godot 路径默认是 `tools\godot\Godot_v4.8-stable_win64.exe`。仓库不包含约 150 MB 的 Godot 运行时；请下载 Godot 4.8 stable Windows x64，并解压到该位置，或把路径换成你的实际路径。

## 一键无界面回归（推荐）

`tools/run_headless_tests.ps1` 覆盖全部无界面测试，包括 v1.2 的新模块、续局协议与 UI 恢复路径。本地运行（日志留在 `%TEMP%\sheriff-lan-tests-*`）：

```powershell
pwsh -NoProfile -File tools\run_headless_tests.ps1
# 或指定 Godot：
pwsh -NoProfile -File tools\run_headless_tests.ps1 -GodotExe 'D:\tools\Godot_v4.8-stable_win64.exe'
# 只跑单进程测试：
pwsh -NoProfile -File tools\run_headless_tests.ps1 -SkipE2E
```

Windows PowerShell 5.1 也可用 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File ...`。

最近一次本机结果（2026-12-19，i5-13400F / RTX 4060 Ti / Windows 11，Godot 4.8.stable；全部 agents 停止后隔离运行）：

```text
ALL HEADLESS TESTS PASSED  (27 passed, 0 failed, 157.9s)
```

- **单进程 21 项**：`extension`、`load_screens`、`main_menu_v12`、`resume_ui_v12`、`ui_kit`、`rules_reference`、`sfx`、`profile_store`、`tutorial_overlay`、`voice_settings`、`table_states`、`table_interactions`、`table_sheriff`、`payment_modal`、`table_royal`、`bot_brain`、`bot_selfplay_base`、`bot_selfplay_royal`、`solo_game`、`lobby_bots_pause`、`timeout_auto`。
- **多进程 6 项**：`net_bot_e2e`（3 进程网络规则对局）、`ui_e2e`（3 进程真实界面对局）、`reconnect_e2e`（断线自动暂停→重连恢复）、`net_v12_room_resume`（子套件，含 5 个场景）、`resume_ui_e2e`（主菜单“继续上一局”冷启动→回座）、`voice_relay_e2e`（3 进程语音 RPC 中继）。
- Runner 在开始和结束时会清理 `user://host_session.json` / `client_session.json`，避免残留续局框影响人工使用。

### v1.2 Net 子套件（`game/tests/run_net_v12_tests.ps1`）

可以单独运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File game\tests\run_net_v12_tests.ps1
# 或：pwsh -NoProfile -File game\tests\run_net_v12_tests.ps1 -Only room
```

隔离运行结果：**5/5 PASS，19.0 s**（在完整 runner 中约 18–21 s）：

| 场景 | 脚本 | 覆盖 |
|---|---|---|
| `timeout_abort` | `test_net_timeout_abort.gd` | 宽限到期回大厅、移除缺座、清存档、无暂停残留 |
| `session_store` | `test_net_session_store.gd` | client_session 读写/清理/损坏/超时；host 存档+seed+actions+summary；独立核心重放与恢复后 view/log/round 一致；恢复后单人+电脑继续跑 AI；game_over/leave/tamper 失败路径；quick+六档；密码不落盘 |
| `room_protocol` | `room_protocol_host.gd` + `room_protocol_client.gd`（wrong/ready/kick） | 4 进程：错密码提示、对密码入座、ready 同步/未全员准备时 start 被拒、踢自己/电脑/越界/对局中报错、踢人后双方同步与被踢端回主菜单显示原因 |
| `host_restore` | `restore_host_crash.gd` + `restore_client.gd` + `restore_host_resume.gd` | host1 断开保留存档 → host2 恢复（同 port）→ 与崩溃前 raw view 一致（round/log/所有座位）；原客户端凭 token 自动重连回座、去暂停；继续推进；leave 清档 |
| `client_resume` | `resume_host.gd` + `resume_client_a.gd` + `resume_client_b.gd` | host 不重启；A 断线退出留下 client_session；B 新进程不调用 join、直接 `resume_saved_client_session()` → `resume_succeeded` + `game_started` → 回原座位并继续；host 暂停/恢复与密码保留 |

完整 runner 中的 `resume_ui_e2e` 复用 `resume_host.gd` + `resume_client_a.gd`，但把 B 换成 `resume_ui_client.gd`：加载真实主菜单 → 看到“上次对局…继续上一局”按钮 → 点击后由 `game_started` 切到牌桌，并验证座位/round/log 与 host 快照一致。`resume_ui_v12` 则覆盖房主在真实主菜单点击“恢复上一局”的流程。

## 1. C++ 规则测试

文件：`native/tests/rules_test.cpp`；只编译 `native/src/ndh_engine.cpp`，不依赖 Godot。

```powershell
g++ -std=c++17 -O1 -I 'native\src' 'native\src\ndh_engine.cpp' 'native\tests\rules_test.cpp' -o 'native\tests\rules_test.exe'
.\native\tests\rules_test.exe
```

最近输出：**`checks=8905 failures=0`**（exit 0；v1.1 的 6656 项全部保留）。

覆盖：

- 3/4/5 人基础牌组、3 人局移除、市场换牌、完整回合、申报属实/不实、贿赂、袋中承诺、罚款/赔偿/抵债、国王/王后与平手判定；
- Royal Goods（7 种 12 张、3 人移除 6 张）、15 槽 counts、catalog 新字段、Royal 不可申报/可贿赂/可抵债、被查没收按 Royal 罚金、国王/王后按 `count_as` 折算、`legal_count` 不含 Royal、`contraband_count` 含 Royal；
- 七张手牌（起手 7、补到 7、市场仍最多弃 5）；
- 随机移除 10 张（洗牌后发牌前；仅记录数量；deck 数、手牌、弃牌堆均正确；可与 Royal 独立组合）；
- `options` 非法值校验、bool 兼容；
- **`quick_game`**：true(3/4/5 人)→total_rounds=3/4/5；false/缺省保持 9/8/10；bool 与 0/1 int 等价；非法值 2/-1/1.0/"true"/null/array 等拒绝且不启动；view.options 与 game_start 日志同步；quick 下关长轮转、round_start 次数、终局与每人恰好一次关长；quick + Royal/7 张/随机移除 10 张整局 autoplay；restart 后 quick 复位；
- 基础与可选规则组合下的 3/4/5 人整局自动推进（含 quick 3/4/5 人 6 局 + 组合 6 局）；当前共 15+ 局 autoplay。

## 2. 原生扩展加载

```powershell
& '.\tools\godot\Godot_v4.8-stable_win64.exe' --headless --path '.\game' --script 'res://tests/test_extension.gd'
```

应看到 `NDHGameCore registered: true`、`start_game: {"ok":true}`；catalog 为 15 种。该测试也在无界面回归里自动运行。

## 3. 无界面 GDScript / UI / AI / 多人测试

### v1.2 模块与主菜单集成

- `tests/test_sfx.gd`：12 个事件全部生成/播放、开关、节流、设置读写、无外部音频文件、headless Dummy 安全；输出 `SFX_TEST_OK events=12 players=3`。
- `tests/test_profile_store.gd`：249–251 项检查：统计/连胜/最近 10 局/8 个成就、幂等 game_key、旧 8 槽与 Royal 15 槽兼容、空/坏视图安全、重置、overlay 打开/关闭；输出 `PROFILE_TEST_OK checks=...`。
- `tests/test_tutorial_overlay.gd`：9 页、上/下/跳过/关闭/末页“开始游戏”、页码、关闭回调恰好一次；输出 `TUTORIAL_TEST_OK pages=9 closed_count=4 ...`。
- `tests/test_voice_settings.gd`：设备枚举/切换/无效回退、输出设备、逐人音量 0/50/100、重置、麦克风电平状态机、overlay 控件与 Esc/关闭。headless Dummy 170 项；`--display-driver headless --audio-driver WASAPI` 179 项；输出 `VOICE_SETTINGS_OK checks=...`。
- `tests/test_main_menu_v12.gd`：主菜单设置弹层打开/关闭、`_fps_option/_fullscreen_check/_display_hint` 仍在、音效 checkbox 切换并恢复、房间密码输入框存在。
- `tests/test_resume_ui_v12.gd`：真实主菜单 → 创建房间 + 2 电脑 → 开局 → 保存 host_session → 模拟崩溃后回主菜单 → 显示“恢复上一局”→ 点击 → 切到牌桌，round/log 与恢复前一致。

### 规则与牌桌 UI

- `tests/test_rules_reference.gd`：规则速查基础/可选规则文案（含快速局）、弹层构建与关闭；
- `tests/test_table_states.gd`：真实核心视图走市场→装袋→申报→检查→本轮结束→下一轮，真实牌桌渲染；
- `tests/test_table_interactions.gd`：直接调用牌桌操作处理函数：市场换牌、装袋、申报、出价弹窗与提交；
- `tests/test_table_sheriff.gd`：真实按钮触发关长操作：选袋、开袋、接受贿赂、结束本轮；
- `tests/test_payment_modal.gd`：欠债弹窗、自动选择、前端校验；
- `tests/test_table_royal.gd`：Royal Goods + 七张手牌 + 随机移除 10 张的 UI：15 种显示、7 张手牌栏、15 行袋中承诺、Royal 货架贿赂、Royal 违禁品抵债、重连遮罩生命周期。
- 终局弹窗现在还会显示奖励明细（`bonuses`）、“查看战绩”按钮与新解锁成就；截图脚本覆盖了奖励明细布局。

### AI 电脑玩家

- `tests/test_bot_brain.gd`：**主测试入口**（无参数，headless，exit 0），约 46–50 秒；`BOT_BRAIN_TEST RESULT PASS checks=892 games=78 steps=15417`。覆盖：
  - base 39 局 + Royal/七张/随机移除 10 张 39 局（3/4/5 人 × 六档难度 × 2 种子 + 混编难度），共 78 局、15417 步；
  - 零非法 action、零卡死、全部到终局；11 种 action 全覆盖、5 阶段全覆盖、袋大小 1–5 全覆盖；
  - 64 项动作形状单测、160 个随机抵债合法性用例、view 不被修改、错误 `you` 视图拒绝、确定性重放 hash 一致；
  - 六档行为差异断言：`赌徒` vs `老好人` 的诚实率 .03 vs .83、袋均 4.99 vs 1.74、报价率 .97 vs .09、检查率 .34 vs .06、金币/袋 14.6 vs 0.2；`大师` 有更高的报价精度与历史学习（12 局均值略低于困难，默认 CLI 下高于困难，测试不承诺每批种子都最高分）；
  - 难度越界自动 clamp（−7→0，99→5）；`DIFFICULTY_NAMES = ["简单","普通","困难","大师","赌徒","老好人"]`。
- `tests/bot_selfplay.gd`：所有座位均由独立 `BotBrain` 通过真实 `NDHGameCore` JSON API 自对弈；每个决定只读取该座位的过滤视图，并断言每一步 `apply_action` 成功、无卡死、到达 `game_over`。
- 无界面回归中跑两组（与 v1.2 一致，六档全跑）：
  - 基础 3/4/5 人 × 0..5 档（18 局，约 10.5 s，`BOT_SELFPLAY RESULT PASS`）；
  - Royal + 七张手牌 + 随机移除 10 张的 3/4/5 人 × 0..5 档（18 局，约 10.5 s，`BOT_SELFPLAY RESULT PASS`）。
- 直接运行/自定义：

```powershell
$godot = '.\tools\godot\Godot_v4.8-stable_win64.exe'
& $godot --headless --path '.\game' --script 'res://tests/bot_selfplay.gd' -- `
    --players 3,4,5 --difficulty 0,1,2,3,4,5 --games 1 --seed-base 2026
& $godot --headless --path '.\game' --script 'res://tests/bot_selfplay.gd' -- `
    --players 3,4,5 --difficulty 0,1,2,3,4,5 --games 1 --seed-base 3026 --royal --hand-size 7 --remove-random 10
```

- 公共 API：`BotBrain.new(catalog["types"], difficulty, seed)` → `decide(view, my_index)`；`difficulty` 0..5 = 简单/普通/困难/大师/赌徒/老好人。测试辅助在 `tests/bot_play_harness.gd`。

### 单人 / AI 混编 / 暂停 / 超时

- `tests/test_solo_game.gd`：Net 层面房主 + 2 个电脑；Royal + 7 张手牌 + 随机移除 10 张；房主座位由 BotBrain 驱动、电脑座位由 Net 本地驱动，整局 9 轮跑到 `game_over`（约 7–8 s；`SOLO_GAME_OK steps≈45 round=9 errors=0`）。
- `tests/test_lobby_bots.gd`：从真实主菜单进入大厅（**带房间密码**），用真实 UI 添加电脑、勾选皇家货物/七张手牌/随机移除 10 张/**快速局**、选择 30 秒限时、开始游戏；检查密码提示、快速局摘要、7 张手牌、121 张牌堆、**total_rounds=3（快速局）**、顶部规则标签/计时/暂停；点房主暂停后等待并确认状态不前进，再继续并推进。
- `tests/test_timeout_auto.gd`：1 秒测试超时；等到只有房主能行动的状态后不提交任何操作，确认 1.35 秒内状态不动、之后由超时自动行动合法推进，且无 action error。
- `tests/reconnect_host.gd` + `tests/reconnect_client.gd`：房主 + 电脑 + 真人客户端；客户端进入牌桌后主动关闭 ENet 连接并自动重连；房主确认自动暂停、120 秒宽限内恢复原座位（索引 2）、取消暂停且 `_disconnected_indices` 清空；客户端确认 `my_index=2`、`you=2`、收到“重连成功”状态并拿到未暂停的新视图。测试把宽限覆盖为 15 秒。
  - 运行：先启动 `reconnect_host.gd`，约 1.2 秒后启动 `reconnect_client.gd`；日志标记 `RECONNECT_HOST_OK` / `RECONNECT_CLIENT_OK`。

### 纯网络机器人 / 真实界面端到端

- `tests/net_host_bot.gd` + `net_client_bot.gd`（+ `net_bot_logic.gd`）：1 房主 + 2 客户端，3 进程经历大厅、**客户端 ready**、开局、9 轮完整对局到终局；验证 ENet、RPC、视图同步和规则核心。
- `tests/ui_e2e_host.gd` + `ui_e2e_client.gd`：房主/客户端从真实主菜单调用真实按钮进入大厅；客户端点击真实的“准备”按钮处理函数；房主等 `all_humans_ready()` 后点开始；双方用测试机器人注入操作但界面渲染每个视图更新；验证真实场景切换、弹窗和 9 轮结束。
- `tests/resume_ui_client.gd` + `resume_host.gd` + `resume_client_a.gd`：见上方 `resume_ui_e2e`。
- 手动运行示例见旧版说明；一般直接用 `tools/run_headless_tests.ps1`。

### 语音 RPC 中继

- `tests/voice_net_host.gd` + `voice_net_client.gd`：3 进程进入同一大厅后启动语音，手工创建播放器并发送合成 640 字节包；验证房主收到 A/B、A/B 互相收到对方和房主（`VOICE_*_OK=true`）。
- `test_voice_settings.gd` 覆盖设备/音量/自检/overlay；`test_voice_windowed.gd` 覆盖真实 WASAPI 输入初始化。
- 这说明语音 RPC、房主转发/解码队列正常，**不替代**真实麦克风/扬声器的主观听感测试（见下）。

## 4. 窗口截图与音频硬件测试（本机）

### 截图

```powershell
$godot = '.\tools\godot\Godot_v4.8-stable_win64.exe'
& $godot --path '.\game' --resolution 1600x900 --script 'res://tests/test_screenshots.gd'
& $godot --path '.\game' --resolution 1600x900 --script 'res://tests/test_screenshots_extra.gd'
& $godot --path '.\game' --resolution 1600x900 --script 'res://tests/test_screenshots_new.gd'
& $godot --path '.\game' --resolution 1600x900 --script 'res://tests/test_screenshots_v12.gd'
```

输出到 `tools/screenshots/`（未跟踪），v1.2 共 01–18：

- 01–04：主菜单（v1.2：房间密码 + 底部新手教学/战绩/设置）、3 人大厅、基础牌桌、基础报价；
- 05–07：5 人牌桌、终局结算（含奖励明细与“查看战绩”）、基础抵债弹窗；
- 08–13：5 人满座 + 全可选规则（含快速局/密码/已准备）大厅、Royal 牌桌、Royal 7 张手牌、规则速查、15 行 Royal 报价、Royal 抵债；
- 14–18：设置弹层（画面/帧率/音效）、新手教学第 1 页、第 3 页（装袋与申报）、战绩与成就墙（临时档案，3 局/8 成就）、语音设置（设备/自检/逐人音量）。

`test_screenshots_new.gd` 会输出 15 行承诺、Royal 抵债自动选择结果和弹窗行数；对应结构/高度断言在 `test_table_royal.gd` 中。`test_screenshots_v12.gd` 不改真实战绩：用 `ProfileStore.set_data_path(user://_shot_profile.cfg)` 的临时档案，结束后恢复默认并删除。

> 注意：`test_screenshots_v12.gd` 会关闭教学（写 `user://tutorial_seen.cfg`、`user://tutorial_seen_v2`、`user://tips_seen_v1`）。为了保证下一次真实启动仍看到首次教学，运行前可备份这些文件、运行后恢复；`test_screenshots_new.gd` 也会写 `tips_seen_v1`。窗口脚本不在 CI 中执行。

### 语音设备初始化

```powershell
& '.\tools\godot\Godot_v4.8-stable_win64.exe' --path '.\game' --script 'res://tests/test_voice_windowed.gd'
```

应看到 `audio_driver=WASAPI`、`capture=true`、`mic=true`、`playback=[1, 2]`，按下/松开 PTT 能产生语音包。`test_voice_settings.gd` 在 WASAPI 下实测枚举 3 输入/2 输出；`Voice.get_mic_level()` 有电平更新但本机采集 PCM 为 0（可能系统麦克风静音/无声），**真实说话时的电平非零与听感仍需人工确认**。这些测试依赖本机真实音频设备，不在 CI 中执行。

### 双机 / 真实麦克风手工验证

本机自动化已覆盖 3 进程真实局域网栈（回环）和语音 RPC 中继；**两台物理电脑、不同防火墙/路由器环境、真实麦克风互通、杀进程/断网续局仍需人工验证**。完整清单见 [two-machine-test.md](two-machine-test.md)。不要把本机回环测试当作真实双机语音或真实双机恢复的替代。

## 5. 画质 / 帧率 / 内存

- 主菜单“设置”里的“画面 / 帧率”：跟随显示器（垂直同步，默认）/60 FPS/无上限；F11 任意界面切换全屏；`user://display_options.cfg` 持久化。
- 此前本机（2560×1440 @ 165 Hz）实测：`follow` 165 FPS；`60` 稳定 60 FPS；`unlimited` 单窗口约 6175 FPS。三窗口空闲约 267–287 MB/窗口，静置/连续跑局后静态内存稳定、无泄漏迹象。
- 相关脚本：`test_display_options.gd`、`perf_display.gd`、`soak_host.gd`/`soak_client.gd`/`soak_active_table.gd`（窗口/耗时较长，不在 CI 中）。

## 6. CI 与独立导出验证

- GitHub Actions workflow：`.github/workflows/ci.yml`（v1.2 未修改 workflow；仍为 Ubuntu C++ + Windows 无界面回归）。
  - `cpp-rules`（Ubuntu）：编译并运行 `rules_test.cpp`，检查 `failures=0`（现为 8905 checks）。
  - `windows-headless`（Windows + Godot 4.8 editor）：校验 DLL 存在，运行 `tools/run_headless_tests.ps1` 的 27 项无界面测试（21 单进程 + 6 多进程；含新 `net_v12_room_resume` 与 `resume_ui_e2e`）。
  - 状态徽章/链接见 README。
- 独立 Windows 导出：`game/export_presets.cfg`（file/product version 已升到 1.2.0.0）+ `tools/export.ps1`；模板来源、产物、校验、已知限制和重导步骤见 [export-notes.md](../tools/export-notes.md)。
- **v1.2.0 Release 验证**（2026-12-19 16:55 +08:00）：
  - 独立 exe 重建：`SheriffLAN.exe` **112,798,432 B**，SHA-256 `837aa67f2d8e33173da732559b1a1cacd1172344215309c59cef724f74a32d79`；release DLL **555,008 B**，SHA-256 `3c5d957d18218b59dc591ee5f2212691484a7cffde52099d334def26446ee120`；FileVersion/ProductVersion `1.2.0.0`；exe+DLL 共 113,353,440 B。
  - `--headless --quit-after 30` 退出码 0；窗口 UIA 首次检测到 9 页新手教学并点击“跳过”，随后走通“创建房间 → 皇家货物/七张手牌/随机移除 10 张 → 添加 2 电脑 → 开始游戏 → 牌桌（第 1 / 9 轮、牌堆 121 张）”；主菜单/大厅中的新密码框、准备状态与 ScrollContainer 不阻断 UIA。
  - release GDExtension 已加载（进程模块为 `ndh_native.windows.template_release.x86_64.dll`）；exe 内嵌 PCK，**同目录必须带 release DLL**；
  - release 模板不响应 `--script`，所以独立 exe 的验证走窗口 UIA 与 `--headless --quit-after`；`exclude_filter="tests/*"` 使最终 PCK 不含开发测试。
- `SheriffLAN.zip` 由 `tools/package.ps1` 重新生成（去掉 `tests/`，含 v1.2 脚本/文档/截图）；独立版 ZIP 由 `dist/standalone_pkg/SheriffLAN-Standalone` 组装；两者与 `SHA256SUMS.txt` 一起附在 v1.2.0 Release（哈希/大小见 Release notes；顶层 `dist/SHA256SUMS.txt`）。发布前已删除导出验证留下的 `tutorial_seen*`/`tips_seen_v1`/`host_session.json`，保证首次启动仍显示新手教学。

## 7. 常见测试日志说明

- `ObjectDB instances were leaked at exit` / RID leak 警告：部分截图/一次性 UI 测试/语音 Dummy 测试在退出时出现，测试进程仍返回 0；正式游戏运行不受影响。
- 无界面测试与截图写 `user://`：显示设置、`audio_options.cfg`、`voice_options.cfg`、`tips_seen_v1`、`tutorial_seen.cfg`、`tutorial_seen_v2`；`--script` 脚本不自动弹教学、不记录真实战绩（`ProfileStore.record_game` 只在真实游玩结束时调用）。
- 续局测试会写/清 `user://host_session.json`、`user://client_session.json`；主 runner 开始与结束都会清掉这些文件。若你正在真实对局中，请不要同时跑测试。
- 无界面回归中每项日志保存在 `%TEMP%\sheriff-lan-tests-<id>\`；失败时会打印末尾日志并在 CI 上传 artifact。Net 子套件自带日志目录 `%TEMP%\ndh-net-v12-<id>\`。
