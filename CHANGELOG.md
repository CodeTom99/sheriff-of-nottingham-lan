# 更新记录

## v1.1.0 — 2026-12-19

### 新增

- **AI 电脑玩家 + 单人模式**：大厅由房主添加 1–4 个电脑（简单/普通/困难），与真人混编为 3–5 席；房主 + 2–4 个电脑即可单机开局。电脑在房主本地用各自过滤视图决策，不读取隐藏信息。
- **Royal Goods 可选规则**：7 种 12 张原创皇家货物卡（青苹果、金苹果、古达奶酪、蓝纹奶酪、黑麦面包、裸麦面包、皇家公鸡）；全部为违禁品，终局按“计为”折算参与国王/王后判定；3 人局移除 6 张。
- **更多可选规则**：七张手牌、开局随机移除 10 张（可与 Royal 独立组合）、行动限时（30/60/90/120 秒）。大厅由房主组合设置。
- **断线重连 / 自动暂停 / 手动暂停**：对局中掉线保留座位并暂停最多 60 秒；同一客户端进程断网恢复后自动回到原座位与视图；房主可在牌桌顶部暂停/继续；宽限期满回大厅。
- **规则速查 / 新手提示**：主菜单“玩法速查”、牌桌“规则”弹层；首次进入牌桌自动弹出一次；内容按本局可选规则动态显示。
- **Windows 独立版**：`SheriffLAN.exe`（Release，内嵌 PCK，带图标与 1.1.0.0 版本资源）+ 同目录 release GDExtension DLL；`tools/export.ps1` 可重复导出。
- **GitHub Actions CI**：C++ 规则测试 + Windows 无界面回归（GDExtension、UI、BotBrain 自对弈、单人、暂停/超时、3 进程网络/UI、重连、语音 RPC 中继）。
- **测试/文档**：`tools/run_headless_tests.ps1` 一键回归；双机/真实麦克风验收清单 `docs/two-machine-test.md`；数据与协议文档更新。

### 规则核心 / 数据

- 卡牌种类从 8 增至 15；所有 counts 数组恒为 15 槽（`legal` 仍为 4）。旧 8 槽 action 会被拒绝。
- `start_game` 新增 `use_royal_goods`、`hand_size`、`remove_random`；`get_view` 根新增 `options`；`get_catalog` 新增 `royal`、`count_as_type`、`count_as_count`。
- 国王/王后使用“合法实体卡 + Royal 折算值”；`legal_count` 不含 Royal，`contraband_count` 含 Royal，`goods_value`/`contraband_value` 含 Royal 面值。
- 新日志：`game_start.options`、`random_remove`（仅数量）；新增 Royal Goods 原画与界面适配。

### 验证

- C++：`checks=6656 failures=0`。
- 无界面回归：19 项全过（0 失败，本机 103.0 s），含 BotBrain 42 局自对弈与 9 局 Royal/七张/随机移除 10 张 CLI 自对弈、单人 9 轮 E2E、暂停/行动超时、3 进程网络/UI、断线重连与语音 RPC 中继。
- 窗口截图 13 张（基础 + Royal + 规则 + 5 人满座 + 弹窗）。
- 独立 Release exe：`--headless --quit-after 30` exit 0；窗口 UIA 走通 创建房间 → 全可选规则 → 2 电脑 → 牌桌（121 张），release GDExtension 已加载；exe 必须与同目录 release DLL 一起分发。
- 物理双机 + 真实麦克风仍需人工按 `docs/two-machine-test.md` 验收。

### 兼容 / 限制

- 存档：无持久化对局存档（原版也没有）；v1.0.0 的联机客户端/主机必须与 v1.1.0 同版本，不能混用（view/counts 形状已变）。
- 无 Promo 牌；无观战/准备/踢真人；无中途加入。
- 重连 token 仅存在客户端进程内存；关闭/重启客户端或房主崩溃无法恢复对局。
- 行动限时是通用数字版计时 + AI 自动行动，不逐袋严格复刻官方 1 分钟检查时限。
- 仓库未附 LICENSE 文件；默认保留所有权利，仅限朋友间私人游玩，勿商用或上架。

## v1.0.0 — 2026-12-15

- 首个公开版本：3–5 人局域网基础游戏、游戏内语音、原版基础流程与计分、原创卡图、Windows 便携 ZIP、显示/帧率选项、C++ 规则测试与 Godot 测试。
