# 测试说明

本项目的测试分成四层：

1. 纯 C++ 规则测试；
2. Godot 原生扩展加载测试；
3. 无界面网络/界面端到端测试；
4. 窗口模式截图和真实音频设备初始化测试。

> 以下命令假设当前目录是仓库根目录，并且 Godot 4.8 可执行文件位于 `tools\godot\Godot_v4.8-stable_win64.exe`。仓库不包含这个约 150 MB 的运行时；请自行下载 Godot 4.8 放到该位置，或把命令中的路径换成你的实际路径。

## 1. C++ 规则测试

文件：`native/tests/rules_test.cpp`

测试内容：

- 3/4/5 人局牌组构成、3 人局移除规则；
- 市场换牌合法性；
- 一轮完整流程；
- 申报属实和申报不实；
- 贿赂接受、袋中承诺与实际支付；
- 罚款、赔偿、货物抵债的合法/非法选择；
- 国王/王后奖励和平手规则；
- 3/4/5 人整局自动推进到终局。

用 MinGW g++ 编译并运行（本机）：

```powershell
cd <仓库根目录>
g++ -std=c++17 -O1 -I 'native\src' 'native\src\ndh_engine.cpp' 'native\tests\rules_test.cpp' -o 'native\tests\rules_test.exe'
.\native\tests\rules_test.exe
```

最近一次输出：`checks=1879 failures=0`。

该测试只编译 `native/src/ndh_engine.cpp`，不依赖 Godot 或 godot-cpp。

## 2. Godot 扩展加载测试

先保证 `game/bin/windows/ndh_native.windows.template_debug.x86_64.dll` 存在并通过过 SCons 构建。

```powershell
& '.\tools\godot\Godot_v4.8-stable_win64.exe' --headless --path '.\game' --script 'res://tests/test_extension.gd' --quit-after 10
```

应看到 `NDHGameCore registered: true`、`start_game: {"ok":true}`。

## 3. 无界面网络与界面端到端测试

### 纯网络机器人（不加载界面）

- 测试脚本：`tests/net_host_bot.gd`、`tests/net_client_bot.gd`、`tests/net_bot_logic.gd`。
- 1 个房主进程 + 2 个客户端进程，经历大厅、开局、9 轮完整对局并到达终局。
- 验证 ENet 连接、大厅、RPC、视图同步和规则核心在真实网络栈下配合工作。

### 真实界面端到端

- 测试脚本：`tests/ui_e2e_host.gd`、`tests/ui_e2e_client.gd`。
- 房主和客户端都从真实主菜单开始，调用真实按钮处理函数进入大厅、开始游戏，随后加载真实牌桌场景。
- 客户端/房主的行动由测试机器人通过 `Net.submit_action` 注入，但界面会渲染每一个视图更新。
- 这一步能捕获界面构建、阶段过渡、结束弹窗、真实场景切换等错误。

### 桌面牌桌交互测试

- `tests/test_table_states.gd`：按真实规则核心视图走过市场、装袋、申报、检查、本轮结束并重新开轮。
- `tests/test_table_interactions.gd`：在假房主环境中直接调用牌桌自己的操作处理函数：市场换牌、装袋、申报、出价弹窗和提交。
- `tests/test_table_sheriff.gd`：通过真实按钮触发关长操作：选择袋子、开袋、接受贿赂、结束本轮。
- `tests/test_payment_modal.gd`：构造欠债视图，测试抵债弹窗组件、自动选择和前端验证。

### 语音 RPC 中继测试

- 测试脚本：`tests/voice_net_host.gd`、`tests/voice_net_client.gd`。
- 1 个房主进程 + 客户端 A + 客户端 B。
- 三个进程进入同一大厅后启动 `Voice`，手工创建播放器并发送合成的 640 字节语音包。
- 验证：房主收到 A、B 的语音；A 收到房主和 B 的语音；B 收到房主和 A 的语音。
- 说明：这验证的是语音 RPC、房主转发和解码队列，不替代真实麦克风/扬声器的主观听感测试。

### 运行 UI 端到端（示例）

先启动房主，等待几秒后再启动两个客户端：

```powershell
$godot = '.\tools\godot\Godot_v4.8-stable_win64.exe'
Start-Process $godot -ArgumentList '--headless','--path','.\game','--script','res://tests/ui_e2e_host.gd'
Start-Sleep 2
Start-Process $godot -ArgumentList '--headless','--path','.\game','--script','res://tests/ui_e2e_client.gd','--','Alice'
Start-Process $godot -ArgumentList '--headless','--path','.\game','--script','res://tests/ui_e2e_client.gd','--','Bob'
```

房主日志应出现以下行，且 stderr 为空：

```text
HOST_UI_TABLE_LOADED
HOST_UI_GAME_OVER rounds=9
```

客户端日志应出现：

```text
CLIENT_UI_TABLE_LOADED name=Alice
CLIENT_UI_GAME_OVER name=Alice rounds=9
```

## 4. 窗口/音频测试

### 截图

```powershell
& '.\tools\godot\Godot_v4.8-stable_win64.exe' --path '.\game' --resolution 1600x900 --script 'res://tests/test_screenshots.gd'
```

截图输出到 `tools/screenshots/`。测试脚本会加载主菜单、大厅、牌桌市场和出价弹窗。

### 语音设备初始化

```powershell
& '.\tools\godot\Godot_v4.8-stable_win64.exe' --path '.\game' --script 'res://tests/test_voice_windowed.gd'
```

应看到 `audio_driver=WASAPI`、`capture=true`、`mic=true`、`playback=[1, 2]`，且按下/松开 PTT 能产生语音包。

### 真实联机语音

有两台电脑或两个可用的麦克风时：

1. 两边都打开游戏，一个人创建房间，另一个人用同一端口加入。
2. 双方进入牌桌，各自戴耳机。
3. 一方按住 V 说话，另一方应能听到。
4. 测试“静音自己”和“关闭收听”。

这一步依赖真实网络和麦克风，建议在正式开局前先做一次。

## 5. 画质、帧率与内存检查

这一版把默认窗口从 1280×720 提到 1600×900，桌面背景重新生成到 2560×1440，卡图/背景启用 mipmap 三线性过滤，并加入全屏/帧率设置（`scripts/display_options.gd` autoload）。

### 显示设置、全屏和 F11

```powershell
& '.\tools\godot\Godot_v4.8-stable_win64.exe' --path '.\game' --script 'res://tests/test_display_options.gd'
& '.\tools\godot\Godot_v4.8-stable_win64.exe' --path '.\game' --script 'res://tests/perf_display.gd'
```

本机（2560×1440 @ 165 Hz，i5-13400F / 16 线程，RTX 4060 Ti）的结果：

- 默认 `follow`：`max_fps=0`，`fps=165.0`，窗口 1600×900（不再锁 60）。
- `60`：`max_fps=60`，独立新进程稳定 `fps=60.0`，vsync 开启。
- `unlimited`：`max_fps=0` 且关闭 vsync；单窗口实测约 **6175 FPS**，耗电/发热显著。
- 全屏：`window_mode=3`、2560×1440；按 F11 能切回 1600×900 窗口；主菜单 OptionButton / CheckBox 与设置同步。

测试会写 `user://display_options.cfg`（本机位于 `%APPDATA%\Godot\app_userdata\诺丁汉警长 · 私人局域网版\`）；删除该文件即可回到默认的 follow + 窗口模式。

### 三窗口静置采样

用真实界面和真实音频三开，进入牌桌后不操作；脚本默认静置 60 秒，每个进程每 5 秒打印引擎内部静态内存、对象数、节点数和孤立节点数（soak_host.gd 使用端口 24604）。

```powershell
& '.\tools\godot\Godot_v4.8-stable_win64.exe' --path '.\game' --script 'res://tests/soak_host.gd'
& '.\tools\godot\Godot_v4.8-stable_win64.exe' --path '.\game' --script 'res://tests/soak_client.gd' -- Alice
& '.\tools\godot\Godot_v4.8-stable_win64.exe' --path '.\game' --script 'res://tests/soak_client.gd' -- Bob
```

画质升级后的采样（1600×900 窗口、三窗口静置约 24 秒、每 2 秒采样一次）：

| 帧率模式 | 单窗口 CPU（16 线程总占用） | 工作集内存 |
|---|---|---|
| 跟随显示器（默认，165 FPS） | 约 1.9%–2.6% | 约 267–287 MB |
| 60 FPS | 约 0.9%–1.6% | 约 267–287 MB |

主机日志：引擎静态内存 110.7 MB，节点数 124，孤立节点 0，静置期间对象/节点数没有增长。升级前旧画质下还做过一次 60 秒静置：工作集约 255–261 MB、静态内存约 112 MB、节点数保持不变。没有发现持续内存增长。

### 连续操作后的界面刷新

```powershell
& '.\tools\godot\Godot_v4.8-stable_win64.exe' --headless --path '.\game' --script 'res://tests/soak_active_table.gd'
```

这个测试用本地规则引擎走完两局 5 人游戏，并把 422 次真实视图更新推送到牌桌界面。结果：静态内存 119.8 MB → 126.1 MB 后稳定，游戏进行中节点数约 134–140，结算弹窗出现时约 189，结束后无残留增长，孤立节点为 0。
