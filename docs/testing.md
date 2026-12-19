# 测试说明

本项目的测试分五层：

1. 纯 C++ 规则测试；
2. Godot 原生扩展加载测试；
3. 无界面 GDScript / UI / AI / 多人端到端测试；
4. 窗口截图与真实音频设备初始化测试；
5. GitHub Actions CI 与本机 Windows 独立导出验证。

> 命令中的 Godot 路径默认是 `tools\godot\Godot_v4.8-stable_win64.exe`。仓库不包含约 150 MB 的 Godot 运行时；请下载 Godot 4.8 stable Windows x64，并解压到该位置，或把路径换成你的实际路径。

## 一键无界面回归（推荐）

`tools/run_headless_tests.ps1` 覆盖全部无界面测试。本地运行（日志留在 `%TEMP%\sheriff-lan-tests-*`）：

```powershell
pwsh -NoProfile -File tools\run_headless_tests.ps1
# 或指定 Godot：
pwsh -NoProfile -File tools\run_headless_tests.ps1 -GodotExe 'D:\tools\Godot_v4.8-stable_win64.exe'
# 只跑单进程测试：
pwsh -NoProfile -File tools\run_headless_tests.ps1 -SkipE2E
```

Windows PowerShell 5.1 也可用 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File ...`。

最近一次本机结果（2026-12-19，i5-13400F / RTX 4060 Ti / Windows 11，Godot 4.8.stable）：

```text
19 passed, 0 failed, 103.0s
```

单进程 15 项：`extension`、`load_screens`、`ui_kit`、`rules_reference`、`table_states`、`table_interactions`、`table_sheriff`、`payment_modal`、`table_royal`、`bot_brain`、`bot_selfplay_base`、`bot_selfplay_royal`、`solo_game`、`lobby_bots_pause`、`timeout_auto`。

多进程 4 项：`net_bot_e2e`（3 进程网络规则对局）、`ui_e2e`（3 进程真实界面对局）、`reconnect_e2e`（断线自动暂停→重连恢复）、`voice_relay_e2e`（3 进程语音 RPC 中继）。

## 1. C++ 规则测试

文件：`native/tests/rules_test.cpp`；只编译 `native/src/ndh_engine.cpp`，不依赖 Godot。

```powershell
g++ -std=c++17 -O1 -I 'native\src' 'native\src\ndh_engine.cpp' 'native\tests\rules_test.cpp' -o 'native\tests\rules_test.exe'
.\native\tests\rules_test.exe
```

最近输出：**`checks=6656 failures=0`**（exit 0）。

覆盖：

- 3/4/5 人基础牌组、3 人局移除、市场换牌、完整回合、申报属实/不实、贿赂、袋中承诺、罚款/赔偿/抵债、国王/王后与平手判定；
- Royal Goods（7 种 12 张、3 人移除 6 张）、15 槽 counts、catalog 新字段、Royal 不可申报/可贿赂/可抵债、被查没收按 Royal 罚金、国王/王后按 `count_as` 折算、`legal_count` 不含 Royal、`contraband_count` 含 Royal；
- 七张手牌（起手 7、补到 7、市场仍最多弃 5）；
- 随机移除 10 张（洗牌后发牌前；仅记录数量；deck 数、手牌、弃牌堆均正确；可与 Royal 独立组合）；
- `options` 非法值校验、bool 兼容；
- 基础与三种可选规则组合下的 3/4/5 人整局自动推进（9 局）。

## 2. 原生扩展加载

```powershell
& '.\tools\godot\Godot_v4.8-stable_win64.exe' --headless --path '.\game' --script 'res://tests/test_extension.gd'
```

应看到 `NDHGameCore registered: true`、`start_game: {"ok":true}`；当前 catalog 为 15 种。该测试也在无界面回归里自动运行。

## 3. 无界面 GDScript / UI / AI / 多人测试

### 规则与牌桌 UI

- `tests/test_rules_reference.gd`：规则速查基础/可选规则文案、弹层构建与关闭；
- `tests/test_table_states.gd`：真实核心视图走市场→装袋→申报→检查→本轮结束→下一轮，真实牌桌渲染；
- `tests/test_table_interactions.gd`：直接调用牌桌操作处理函数：市场换牌、装袋、申报、出价弹窗与提交；
- `tests/test_table_sheriff.gd`：真实按钮触发关长操作：选袋、开袋、接受贿赂、结束本轮；
- `tests/test_payment_modal.gd`：欠债弹窗、自动选择、前端校验；
- `tests/test_table_royal.gd`：Royal Goods + 七张手牌 + 随机移除 10 张的 UI：15 种显示、7 张手牌栏、15 行袋中承诺、Royal 货架贿赂、Royal 违禁品抵债、重连遮罩生命周期。

### AI 电脑玩家

- `tests/test_bot_brain.gd`：**主测试入口**（无参数，headless，exit 0），约 29–32 秒；`BOT_BRAIN_TEST RESULT PASS checks=723 games=42 steps=7990`。覆盖：
  - base 21 局 + Royal/七张/随机移除 10 张 21 局（3/4/5 人 × 三档难度 × 2 种子 + 混编难度），共 42 局、7990 步；
  - 零非法 action、零卡死、全部到终局；11 种 action 全覆盖、5 阶段全覆盖、袋大小 1–5 全覆盖；
  - 57 项动作形状单测、160 个随机抵债合法性用例、view 不被修改、错误 `you` 视图拒绝、确定性重放 hash 一致；
  - Royal 局最终货架共 79 张 Royal、被检查 33 张，确认 15 种卡实际参与。
- `tests/bot_selfplay.gd`：所有座位均由独立 `BotBrain` 通过真实 `NDHGameCore` JSON API 自对弈；每个决定只读取该座位的过滤视图，并断言每一步 `apply_action` 成功、无卡死、到达 `game_over`。
- 无界面回归中跑两组：
  - 基础 3/4/5 人 × 简单/普通/困难（9 局，约 6.0 s，`BOT_SELFPLAY RESULT PASS`）；
  - Royal + 七张手牌 + 随机移除 10 张的 3/4/5 人 × 三档难度（9 局，约 5.6 s，`BOT_SELFPLAY RESULT PASS`）。
- 直接运行/自定义：

```powershell
$godot = '.\tools\godot\Godot_v4.8-stable_win64.exe'
& $godot --headless --path '.\game' --script 'res://tests/bot_selfplay.gd' -- `
    --players 3,4,5 --difficulty 0,1,2 --games 1 --seed-base 2026
& $godot --headless --path '.\game' --script 'res://tests/bot_selfplay.gd' -- `
    --players 3,4,5 --difficulty 0,1,2 --games 1 --seed-base 3026 --royal --hand-size 7 --remove-random 10
```

- 公共 API：`BotBrain.new(catalog["types"], difficulty, seed)` → `decide(view, my_index)`；`difficulty` 0/1/2 = 简单/普通/困难。测试辅助在 `tests/bot_play_harness.gd`。

### 单人 / AI 混编 / 暂停 / 超时

- `tests/test_solo_game.gd`：Net 层面房主 + 2 个电脑；Royal + 7 张手牌 + 随机移除 10 张；房主座位由 BotBrain 驱动、电脑座位由 Net 本地驱动，整局 9 轮跑到 `game_over`（约 8 s；最近 `SOLO_GAME_OK steps≈45 round=9 errors=0`）。
- `tests/test_lobby_bots.gd`：从真实主菜单进入大厅，用真实 UI 添加普通/困难电脑、勾选三个可选规则、选择 30 秒限时、开始游戏；检查 7 张手牌、121 张牌堆、顶部规则标签/计时/暂停；点房主暂停后等待并确认状态不前进，再继续并推进。
- `tests/test_timeout_auto.gd`：1 秒测试超时；等到只有房主能行动的状态后不提交任何操作，确认 1.35 秒内状态不动、之后由超时自动行动合法推进，且无 action error。
- `tests/reconnect_host.gd` + `tests/reconnect_client.gd`：房主 + 电脑 + 真人客户端；客户端进入牌桌后主动关闭 ENet 连接并自动重连；房主确认自动暂停、60 秒宽限内恢复原座位（索引 2）、取消暂停且 `_disconnected_indices` 清空；客户端确认 `my_index=2`、`you=2`、收到“重连成功”状态并拿到未暂停的新视图。
  - 运行：先启动 `reconnect_host.gd`，约 1.2 秒后启动 `reconnect_client.gd`；日志标记 `RECONNECT_HOST_OK` / `RECONNECT_CLIENT_OK`。

### 纯网络机器人 / 真实界面端到端

- `tests/net_host_bot.gd` + `net_client_bot.gd`（+ `net_bot_logic.gd`）：1 房主 + 2 客户端，3 进程经历大厅、开局、9 轮完整对局到终局；验证 ENet、RPC、视图同步和规则核心。
- `tests/ui_e2e_host.gd` + `ui_e2e_client.gd`：房主/客户端从真实主菜单调用真实按钮进入大厅、开始游戏并加载牌桌；双方用测试机器人注入操作但界面渲染每个视图更新；验证真实场景切换、弹窗和 9 轮结束。
- 手动运行示例见旧版说明；一般直接用 `tools/run_headless_tests.ps1`。

### 语音 RPC 中继

- `tests/voice_net_host.gd` + `voice_net_client.gd`：3 进程进入同一大厅后启动语音，手工创建播放器并发送合成 640 字节包；验证房主收到 A/B、A/B 互相收到对方和房主（`VOICE_*_OK=true`）。
- 这说明语音 RPC、房主转发/解码队列正常，**不替代**真实麦克风/扬声器的主观听感测试（见下）。

## 4. 窗口截图与音频硬件测试（本机）

### 截图

```powershell
$godot = '.\tools\godot\Godot_v4.8-stable_win64.exe'
& $godot --path '.\game' --resolution 1600x900 --script 'res://tests/test_screenshots.gd'
& $godot --path '.\game' --resolution 1600x900 --script 'res://tests/test_screenshots_extra.gd'
& $godot --path '.\game' --resolution 1600x900 --script 'res://tests/test_screenshots_new.gd'
```

输出到 `tools/screenshots/`（未跟踪）：

- 01–04：主菜单、3 人大厅、基础牌桌、基础报价；
- 05–07：5 人牌桌、终局结算、基础抵债弹窗；
- 08–13：5 人满座 + 全可选规则大厅、Royal 牌桌、Royal 7 张手牌、规则速查、15 行 Royal 报价、Royal 抵债。

`test_screenshots_new.gd` 会输出 15 行承诺、Royal 抵债自动选择结果和弹窗行数；对应结构/高度断言在 `test_table_royal.gd` 中。这些脚本必须在窗口模式运行，不在 CI 中执行。

### 语音设备初始化

```powershell
& '.\tools\godot\Godot_v4.8-stable_win64.exe' --path '.\game' --script 'res://tests/test_voice_windowed.gd'
```

应看到 `audio_driver=WASAPI`、`capture=true`、`mic=true`、`playback=[1, 2]`，按下/松开 PTT 能产生语音包。该测试依赖本机真实音频设备，不在 CI 中执行。

### 双机 / 真实麦克风手工验证

本机自动化已覆盖 3 进程真实局域网栈（回环）和语音 RPC 中继；**两台物理电脑、不同防火墙/路由器环境、真实麦克风互通仍需人工验证**。完整清单见 [two-machine-test.md](two-machine-test.md)。不要把本机回环测试当作真实双机语音的替代。

## 5. 画质 / 帧率 / 内存

- 主菜单“画面 / 帧率”：跟随显示器（垂直同步，默认）/60 FPS/无上限；F11 任意界面切换全屏；`user://display_options.cfg` 持久化。
- 此前本机（2560×1440 @ 165 Hz）实测：`follow` 165 FPS；`60` 稳定 60 FPS；`unlimited` 单窗口约 6175 FPS。三窗口空闲约 267–287 MB/窗口，静置/连续跑局后静态内存稳定、无泄漏迹象。
- 相关脚本：`test_display_options.gd`、`perf_display.gd`、`soak_host.gd`/`soak_client.gd`/`soak_active_table.gd`（窗口/耗时较长，不在 CI 中）。

## 6. CI 与独立导出验证

- GitHub Actions workflow：`.github/workflows/ci.yml`。
  - `cpp-rules`（Ubuntu）：编译并运行 `rules_test.cpp`，检查 `failures=0`；
  - `windows-headless`（Windows + Godot 4.8 editor）：校验 DLL 存在，运行 `tools/run_headless_tests.ps1` 的全部 19 项无界面测试。
  - CI 状态徽章/链接见 README。
- 独立 Windows 导出：`game/export_presets.cfg` + `tools/export.ps1`；模板来源、产物、校验、已知限制和重导步骤见 [export-notes.md](../tools/export-notes.md)。
- 2026-12-19 最终 Release 验证（`SheriffLAN.exe` 112,667,080 B，SHA-256 `c7ef43eb…1f55f`；release DLL 554,496 B，SHA-256 `0d1e7c84…a2862`）：
  - `--headless --quit-after 30`：exit 0，无错误；
  - 窗口 UIA（`--accessibility always`）：主菜单 → 创建房间 → 勾选皇家货物/七张手牌/随机移除 10 张 → 添加 2 个电脑 → 开始游戏 → 牌桌显示 `第 1 / 9 轮`、`可选：皇家货物 · 七张手牌 · 随机移除 10 张`、`牌堆 · 121 张`；进程确认加载 `ndh_native.windows.template_release.x86_64.dll`，说明 release GDExtension 在独立 exe 中工作；
  - exe 内嵌 PCK；**同目录必须带 release DLL**（只复制 exe 时主菜单可开，但开始游戏报“无法加载规则模块 NDHGameCore”）。
  - release 模板不响应 `--script`，所以独立 exe 不能直接跑 `test_extension.gd`；用的是上面的窗口 UIA 全流程和 `--headless --quit-after`。`exclude_filter="tests/*"` 使最终 PCK 不含开发测试。
- 发布产物 `SheriffLAN.zip` 由 `tools/package.ps1` 重新生成；独立版 `SheriffLAN.exe` 由 `tools/export.ps1` 生成，二者都会附在新 Release。

## 7. 常见测试日志说明

- `ObjectDB instances were leaked at exit` / RID leak 警告：部分截图或一次性 UI 测试脚本在退出时出现，测试进程仍返回 0；正式游戏运行不受影响。
- 测试/截图写 `user://` 下的显示设置和 `tips_seen_v1`；自动化脚本（`--script`）不自动弹新手提示，正常双击启动才会。
- 无界面回归中每项日志保存在 `%TEMP%\sheriff-lan-tests-<id>\`；失败时会打印末尾日志并在 CI 上传 artifact。
