# Godot 4.8 Windows x64 独立导出说明

> **v1.2.0 最新导出（2026-12-19 16:55 +08:00）**：`SheriffLAN.exe` 112,798,432 B，SHA-256 `837aa67f2d8e33173da732559b1a1cacd1172344215309c59cef724f74a32d79`；release DLL 555,008 B，SHA-256 `3c5d957d18218b59dc591ee5f2212691484a7cffde52099d334def26446ee120`；FileVersion/ProductVersion **1.2.0.0**。自动验证通过：`--headless --quit-after 30` 退出 0；窗口 UIA 检测到**首次启动的 9 页新手教学并点击“跳过”**，随后走通 创建房间 → 皇家货物/七张手牌/随机移除 10 张 → 2 电脑 → 开始游戏 → 牌桌（第 1 / 9 轮、牌堆 121 张），并确认加载 release GDExtension。完整数据见 §12。下方 §1–§11 保留为 v1.1.0 历史记录。
>
> 最后更新：2026-12-19 16:58（Asia/Shanghai） · 状态：**成功** · 版本：1.2.0.0
>
> 最终导出 2026-12-19 15:07:54 +08:00，已包含 lead 15:05:02 对 `game_table.gd` 的运行时修复
> （`_maybe_show_first_rules` 等视图到达后再弹首次规则）；15:06 与 15:07 各重导一次，以最终 15:07:54 结果为准。
>
> 本文记录 `D:\NDH` 的《诺丁汉警长 · 私人局域网版》Godot 4.8 工程如何导出为
> Windows x64 独立可执行文件，以及模板来源、图标、参数、验证证据、限制和复现步骤。

## 0. 结论速览

| 项目 | 结果 |
|---|---|
| 导出模式 | Windows Desktop / **Release** / x86_64 |
| 最终导出时间 | **2026-12-19 16:55:47 +08:00**（v1.2.0；v1.1 的 15:07:54 记录见 §12/历史） |
| 导出产物 | `dist/standalone/SheriffLAN.exe`（**112,798,432 B**，SHA-256 `837aa67f…2d79`） |
| 必需 sidecar | `dist/standalone/ndh_native.windows.template_release.x86_64.dll`（**555,008 B**，SHA-256 `3c5d957d…e120`） |
| 包合计 | **113,353,440 B**（exe + 必需 DLL） |
| PCK | **已内嵌**于 exe（`binary_format/embed_pck=true`，文件尾 `GDPC` trailer 确认），没有单独 `.pck` |
| 版本资源 | FileVersion/ProductVersion **`1.2.0.0`**；ProductName `SheriffLAN`；CompanyName `NDH Private LAN`；Copyright `Private fan edition - non-official, not for sale.` |
| 图标 | `tools/app_icon.ico`（256/128/64/48/32/16 六帧）已写入 exe；从最终 exe 提取出 32×32 图标确认 |
| 导出模板 | 官方 `4.8.stable` 的 `windows_release_x86_64.exe`（104,544,768 B，SHA-256 `582330ed…f9eb`） |
| 模板位置 | `%APPDATA%\Godot\export_templates\4.8.stable\` |
| 验证 | ① `--headless --quit-after 30` 主菜单启动 exit 0 无错误；② 窗口 UIA 检测到首次教学并点“跳过”，再走完 主菜单→创建房间→Royal Goods+七张手牌+随机移除 10 张→2 电脑→开始游戏→牌桌（`第 1 / 9 轮`、`牌堆 · 121 张`）；③ 进程模块确认加载 release GDExtension DLL；④ 只复制 exe 的负向测试见 v1.1 历史记录（v1.2 仍要求同目录 DLL） |

**最重要的分发要求：`SheriffLAN.exe` 与 `ndh_native.windows.template_release.x86_64.dll` 必须放在同一目录一起分发。**
PCK/游戏数据是单文件内嵌的，但 GDExtension 动态库不能从 PCK 加载；Godot 会把它复制到 exe 旁边。
只复制 exe 时主菜单、大厅仍能打开，但点“开始游戏”会提示“无法加载规则模块 NDHGameCore”（见 §8.5）。

## 1. 交付物

| 路径 | 说明 |
|---|---|
| `game/export_presets.cfg` | “Windows Desktop” 导出预设（Release、x86_64、embed_pck、图标、版本信息、排除 `tests/*`） |
| `tools/export.ps1` | 一键导出 + 自动验证脚本（PowerShell 5.1，UTF-8 **带 BOM**，因为 UIA 控件名含中文） |
| `tools/app_icon.ico` | 由 `game/assets/art/app_icon.png` 生成的多尺寸 Windows 图标（167,108 B） |
| `tools/export-notes.md` | 本文件 |
| `dist/standalone/` | 最终产物、`SHA256SUMS.txt`、`README.txt`、`logs/`、`screenshots/` |

`dist/standalone/` 最终内容（15:04 快照）：

```
SheriffLAN.exe                                    112,667,080 B
ndh_native.windows.template_release.x86_64.dll     554,496 B
SHA256SUMS.txt                                     196 B
README.txt                                         分发/启动说明（中文）
screenshots/01-main-menu.png                       2,144,367 B
screenshots/02-lobby-royal-options.png             1,434,234 B
screenshots/03-game-table-royal.png                1,378,735 B
logs/verification-release.txt                      验证汇总
logs/export-release.log                            Godot 导出日志（8,441 B；0 条 tests/，10 个运行时 .gdc）
logs/smoke-headless-release.log                    headless 启动日志（73 B）
logs/ui-smoke-release.log / ui-smoke-release.stderr.log（133 B，仅 ObjectDB 退出警告，见 §7.2）
logs/ui-smoke-evidence.txt                         UI 自动化证据（UIA 文本）
logs/exe-icon.png                                  从最终 exe 提取的 32×32 图标
logs/exe-only-negative-test.txt                    不带 DLL 的负向测试记录（1,116 B）
```

`SHA256SUMS.txt`（最终、已与实算复核）：

```
c7ef43ebede2a682fe6ed4fa836a46ba6bdcb417985a283c5dde7f46d2a1f55f  SheriffLAN.exe
0d1e7c84c49a8255b6eb8fd138abdfed88ce5087d7b3d286214b5874d5ea2862  ndh_native.windows.template_release.x86_64.dll
```

其它关键文件哈希（便于核对）：

| 文件 | 大小 (B) | SHA-256 |
|---|---:|---|
| `tools/app_icon.ico` | 167,108 | `bdf9456742a86b888a18605696cfeb6827bf48f798ea855bbe9ca80b7822f75b` |
| `%APPDATA%\Godot\export_templates\4.8.stable\windows_release_x86_64.exe` | 104,544,768 | `582330ed96d4981bc408e6db5cf2c46033c5e46c43254f229a6ab1ee1711f9eb` |
| 同目录 `windows_release_x86_64_console.exe` | 193,225 | `807045fc41f3a28a2340e142399b9985c39de764fee3f07dcd682da0596e9abe` |
| 同目录 `version.txt`（内容 `4.8.stable`） | 11 | `e176cfdca00931c30c1f60a3958fd0003733c662b59e8d60e551c20c71373d4f` |

## 2. 环境

- 工程：`D:\NDH`，Godot 工程根 `D:\NDH\game`（`project.godot`，`config/features=PackedStringArray("4.8", "GL Compatibility")`）。
- 编辑器：`tools\godot\Godot_v4.8-stable_win64.exe`，`--version` = `4.8.stable.official.6b1d9928d`；同目录有 `Godot_v4.8-stable_win64_console.exe`（控制台包装器，脚本用它捕获输出与退出码）。
- 系统：Windows 11 Build 26100，Windows PowerShell 5.1；桌面 2560×1440；GPU NVIDIA RTX 4060 Ti（OpenGL 3.3 Compatibility，驱动 610.88）。
- 原生扩展：`game\bin\windows\ndh_native.windows.template_release.x86_64.dll`（554,496 B，SHA-256 `0d1e7c84…a2862`；与 `dist\standalone` 内的 sidecar 哈希一致）；另有 `ndh_native.windows.template_debug.x86_64.dll`（614,400 B）供调试运行。
  - 由 core-rules 在改完规则核心后构建（`native/custom.py`：`disable_exceptions = False`；命令 `python -m SCons target=template_release -j 8`，debug 同理）。**本导出任务未改 `native/`，也未自行重编 DLL。**
- 未修改 `game/project.godot`、`game/ndh_native.gdextension`、任何游戏脚本/场景/全部 PNG 内容；不需要改它们就能导出。
- 未改 `README.md` 与 `docs/`；本说明位于 `tools/` 下。
- 没有 commit / push。

## 3. 导出模板

### 3.1 官方来源

Godot 4.8-stable 的 GitHub Release（`https://api.github.com/repos/godotengine/godot/releases/tags/4.8-stable`，published 2026-12-10T19:16:23Z）中：

- `Godot_v4.8-stable_export_templates.tpz`：**1,351,038,273 B**（约 1.26 GiB）
  `https://github.com/godotengine/godot/releases/download/4.8-stable/Godot_v4.8-stable_export_templates.tpz`
- 该 tpz 内含 Android/iOS/Linux/macOS/visionOS/Web/Windows 全平台模板及 `templates/version.txt`。

本机只需要 Windows x64 Release 模板。**没有下载整包**：用 HTTP Range 读取 tpz 的 ZIP 中央目录，只取以下 3 个条目（读 compressed range → zlib 解压 → 校验 ZIP 内的 CRC32）；分片用 10 路并发，通过 `gh-proxy.com` 镜像读取，总耗时约 106 秒（35.7 MiB 压缩数据，约 380 KiB/s）。

| tpz 内条目 | 压缩后 (B) | 解压后 (B) | ZIP CRC32 | 安装后 SHA-256 |
|---|---:|---:|---|---|
| `templates/windows_release_x86_64.exe` | 37,350,836 | 104,544,768 | `e5da8db7` | `582330ed…f9eb` |
| `templates/windows_release_x86_64_console.exe` | 77,860 | 193,225 | `8ab19aab` | `807045fc…e9abe` |
| `templates/version.txt` | 11 | 11 | `1a690813` | `e176cfdc…73d4f`（内容 `4.8.stable`） |

> Debug 模板（`windows_debug_x86_64*.exe`）**没有安装**；本次只做 Release 导出，`tools/export.ps1` 也只支持 Release。

### 3.2 安装位置

复制到 Godot 4.8 的每用户模板目录（不存在则创建）：

```
C:\Users\50247\AppData\Roaming\Godot\export_templates\4.8.stable\
  windows_release_x86_64.exe
  windows_release_x86_64_console.exe
  version.txt
```

即 `%APPDATA%\Godot\export_templates\4.8.stable\`。Godot 通过 `version.txt` 识别为 `4.8.stable` 模板。
如果整包下载，可把 tpz 改名/解压后把 `templates\windows_release_x86_64*.exe` 与 `version.txt` 放进该目录（仅这些文件即可）。

### 3.3 网络情况与已尝试 URL

- 本机系统代理设置 `ProxyEnable=0`、`ProxyServer=127.0.0.1:7890`，但 7890 无监听；WinHTTP 为 direct；没有可用的 HTTP/SOCKS 代理进程。最终走直连 + 第三方 GitHub 镜像。
- 直连 `github.com` / `release-assets.githubusercontent.com` 不稳定：HEAD 偶尔 200，随后 curl 连接超时/重置；实测 4 MiB range 60 秒只到 1 MiB（约 17 KiB/s）后超时。
- 成功路径：`https://gh-proxy.com/https://github.com/godotengine/godot/releases/download/4.8-stable/Godot_v4.8-stable_export_templates.tpz`
  返回 `200`、`Content-Length: 1351038273`、`Accept-Ranges: bytes`；并行 range 约 380 KiB/s（单连接约 111 KiB/s）。
- 其它尝试过但不采用的 URL（均因慢/超时/404/HTML 被弃）：
  - `https://gh-proxy.org/https://github.com/.../Godot_v4.8-stable_export_templates.tpz`（约 17 KiB/s，超时）
  - `https://ghproxy.net/https://github.com/...`（约 14 KiB/s，超时）
  - `https://github.moeyy.xyz/...`、`https://gh.llkk.cc/...`（连接超时）；`https://ghproxy.cc/...`（DNS 解析失败）；`https://gh-proxy.net/...`（返回 HTML，非文件）
  - `https://downloads.godotengine.org/?version=4.8&flavor=stable&slug=export_templates`（404）
  - `https://downloads.tuxfamily.org/godotengine/4.8/Godot_v4.8-stable_export_templates.tpz`（TLS 握手失败）
  - `https://downloads.sourceforge.net/project/godot-engine.mirror/4.8-stable/Godot_v4.8-stable_export_templates.tpz`（跳到 HTML 页面，不是直接文件）
- 由于经过第三方镜像，**以 ZIP 内 CRC32 + 解压后 SHA-256 双重核对**（上表）；若重新下载得到不同 SHA-256，不要使用。
- 临时下载脚本与暂存放在 `%TEMP%\ndh_export_tpl\`（不随仓库交付）。

## 4. 应用图标

来源：`game/assets/art/app_icon.png`（512×512 RGBA，原画：金框酒红底 + 城门/钥匙/钱袋徽章）。

用 Python 3.12 + Pillow 13.0.0 生成 `tools/app_icon.ico`（256/128/64/48/32/16）：

```python
from PIL import Image
im = Image.open("game/assets/art/app_icon.png").convert("RGBA")
im.save("tools/app_icon.ico", format="ICO",
        sizes=[(256, 256), (128, 128), (64, 64), (48, 48), (32, 32), (16, 16)])
```

- 输出 167,108 B；Pillow 回读 `info['sizes']` 六帧齐全，逐帧 `load()` 正常；SHA-256 `bdf94567…22f75b`。
- 预设里 `application/icon="../tools/app_icon.ico"`（相对 `game/` 工程目录；Godot 导出时以工程目录为 CWD 解析，`ProjectSettings.globalize_path` 得 `D:/NDH/game/../tools/app_icon.ico`，已实测 `FileAccess.file_exists=true`）。这样不必把 `.ico` 拷进 `game/`（保持游戏目录干净；**若只保留 `game/` 单独导出，请把 ico 放进工程并改此路径**）。
- `application/icon_interpolation=4`（Lanczos 缩放，仅对非 .ico 源生效；本处为 .ico 直通）；`application/modify_resources=true`。
- 最终 exe 的资源图标已写入：`[System.Drawing.Icon]::ExtractAssociatedIcon` 提取并保存为 `dist/standalone/logs/exe-icon.png`（32×32，图案正确）。
- 运行时窗口图标仍由 `main_menu.gd` 用 `Kit.runtime_texture("res://assets/art/app_icon.png")` 设置，与导出 exe 图标一致。
- 可在仓库根重复生成（示例）：
  `& 'C:\Users\50247\AppData\Local\Programs\Python\Python312\python.exe' -c "from PIL import Image; im=Image.open(r'game/assets/art/app_icon.png').convert('RGBA'); im.save(r'tools/app_icon.ico', format='ICO', sizes=[(256,256),(128,128),(64,64),(48,48),(32,32),(16,16)])"`

## 5. `game/export_presets.cfg` 关键设置

预设名 **`Windows Desktop`**（脚本按此名调用；带空格在 PowerShell 里必须保留引号）。完整文件见仓库，关键项：

| 键 | 值 | 说明 |
|---|---|---|
| `platform` | `Windows Desktop` | Windows 桌面平台 |
| `export_filter` | `all_resources` | 导出全部资源 + 脚本 |
| `include_filter` | `""` | — |
| `exclude_filter` | `tests/*` | **不把开发/自测脚本打进发布包**；若要带 tests 改为空字符串后重导 |
| `export_path` | `../dist/standalone/SheriffLAN.exe` | 相对工程目录；`export.ps1` 传绝对路径覆盖，两者一致 |
| `script_export_mode` | `2` | GDScript 以压缩二进制 token 导出（`.gdc` + `.gd.remap`） |
| `encrypt_pck` / `encrypt_directory` | `false` | 未加密 |
| `binary_format/embed_pck` | `true` | 游戏数据 PCK 内嵌进 exe；无单独 `.pck` |
| `binary_format/architecture` | `x86_64` | 64 位 |
| `texture_format/s3tc_bptc` | `true` | 默认纹理解压格式；`etc2_astc=false` |
| `debug/export_console_wrapper` | `1` | 仅 Debug 生成 console 包装器；Release 不生成（发布只有 1 个 exe + 1 DLL） |
| `application/modify_resources` | `true` | 写 PE 资源（图标/版本信息） |
| `application/icon` | `../tools/app_icon.ico` | 多尺寸 ico（见 §4） |
| `application/file_version` / `product_version` | `1.2.0.0` | 4 段版本号，Windows 版本资源；`project.godot` 没有 `config/version`，以这里为准（v1.1 时为 1.1.0.0） |
| `application/company_name` | `NDH Private LAN` | |
| `application/product_name` | `SheriffLAN` | |
| `application/file_description` | `Sheriff of Nottingham - Private LAN Edition` | |
| `application/copyright` | `Private fan edition - non-official, not for sale.` | 公开仓库可接受的表述 |
| `codesign/enable` | `false` | **未签名**（没有可用证书）；需要时填入证书参数或导出后 `signtool`，再重算 `SHA256SUMS.txt` |
| `application/export_angle` / `export_d3d12` | `0` / `0` | Auto；本工程用 GL Compatibility 渲染器 |
| `ssh_remote_deploy/enabled` | `false` | 未启用远程部署 |

版本号升级方式：同时改 `application/file_version` 与 `application/product_version`（四段、不能带 `-`），重跑 `tools/export.ps1`，检查输出里的 `Version info` 与 `verification-release.txt`。v1.1 从 1.0.0.0 升到 1.1.0.0；v1.2 已升到 **1.2.0.0** 并重新导出（见 §12）。

## 6. 一键导出与自动验证：`tools/export.ps1`

从仓库根（或任意目录）运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\export.ps1
```

可选参数：

| 参数 | 作用 |
|---|---|
| `-GodotExe <path>` | 显式指定 Godot 4.8 编辑器（默认 `tools\godot\Godot_v4.8-stable_win64_console.exe`，其次 `...win64.exe`；也支持 `$env:GODOT_EXE`） |
| `-TemplatesDir <dir>` | 模板根目录（默认 `%APPDATA%\Godot\export_templates`） |
| `-NoVerify` | 只导出，不做导出后冒烟测试 |
| `-SkipUiSmoke` | 只跑 headless 启动测试，跳过窗口化 UIA 测试（无桌面会话的机器用） |

脚本流程：

1. 前置检查：`game\project.godot`、`export_presets.cfg` 与预设名、Godot 编辑器、`4.8.stable\windows_release_x86_64.exe`（≥10 MB）、`game\bin\windows\ndh_native.windows.template_release.x86_64.dll`、`tools\app_icon.ico`（缺图标仅警告）。
2. 清理旧的 `SheriffLAN.exe/.pck/.console.exe`、旧 sidecar DLL、旧 `SHA256SUMS.txt`（保留 logs/screenshots）。
3. 调用（工作目录 = `game\`）：
   `Godot_v4.8-stable_win64_console.exe --headless --path D:\NDH\game --export-release "Windows Desktop" D:\NDH\dist\standalone\SheriffLAN.exe`
   捕获 stdout/stderr、退出码，写 `logs/export-release.log` / `.stderr.log`；过滤进度行后回显。
4. 检查产物：大小 > 20 MB；无单独 `.pck`；sidecar DLL 存在且 SHA-256 与 `game/bin/windows` 源文件一致；PE `MZ`→`PE\0\0` + machine `0x8664`；文件尾找内嵌 PCK 的 `GDPC` trailer；读取并打印 `VersionInfo`；用 `ExtractAssociatedIcon` 导出 `logs/exe-icon.png`；写 `SHA256SUMS.txt`（exe + DLL 两项）。
5. **Smoke 1**：`SheriffLAN.exe --headless --quit-after 30` → 退出码必须 0、日志必须有 `Godot Engine v4.8.stable`、不得出现 `ERROR/SCRIPT ERROR/FATAL/...` 行；日志 `logs/smoke-headless-release.log`。
6. **Smoke 2（窗口化 UIA）**：见 §7.2；失败会抛错并保留日志。
7. 写 `logs/verification-release.txt` 并输出汇总；全部通过退出码 0。

最终运行（2026-12-19 15:07:54）：Godot 导出耗时 7.4 s、退出码 0；Smoke 1 通过；Smoke 2 通过（详见 §7）。

> `tools/export.ps1` 必须保存为 **UTF-8 with BOM**：Win PowerShell 5.1 会把无 BOM 的 UTF-8 当 ANSI，导致中文 UIA 名称/正则解析乱码并报语法错误。若编辑后保存丢失 BOM，请用 `Set-Content -Encoding UTF8` 重新保存。

## 7. 验证证据

> 本节 7.1–7.6 及 §1–§6、§8–§11 的数值/哈希为 **v1.1.0 历史记录**；v1.2.0 的最新导出与验证见 §12。

最终导出/验证时间：**2026-12-19 15:07:54 +08:00**（已含 lead 15:05:02 的 `game_table.gd` 首次规则修复）。原始记录在 `dist/standalone/logs/verification-release.txt`、`ui-smoke-evidence.txt`、`export-release.log` 等。

### 7.1 静态检查

- `SheriffLAN.exe` = 112,667,080 B，SHA-256 `c7ef43eb…1f55f`，PE machine `0x8664`；文件尾有内嵌 PCK 的 `GDPC` 标记（exe 内含游戏数据，无 `.pck`）。
- `VersionInfo` 实读：`FileVersion=1.1.0.0`、`ProductVersion=1.1.0.0`、`CompanyName=NDH Private LAN`、`ProductName=SheriffLAN`、`FileDescription=Sheriff of Nottingham - Private LAN Edition`、`LegalCopyright=Private fan edition - non-official, not for sale.`（与预设一致）。
- 图标：`logs/exe-icon.png` 可正常打开，图案与 `app_icon.png` 一致。
- DLL 源/产物 SHA-256 一致（`0d1e7c84…a2862`）；`SHA256SUMS.txt` 与实算一致。
- 导出日志确认 PCK 内脚本为 10 个运行时 `.gdc`（`bot_brain, display_options, game_table, lobby, log_formatter, main_menu, net, rules_reference, ui_kit, voice`）+ 3 个场景 + 18 张 art ctex + `ndh_native.gdextension`；**0 条 `tests/` 文件**（`exclude_filter="tests/*"` 生效）。

### 7.2 窗口化 UI 自动化（证明 release exe 内 GDExtension / NDHGameCore 可用）

为什么不用 `--script`：最终 exe 的 `--help`（release export template）里**没有 `--script` 选项**（只有 `--headless` 说明里提到它，但 release template 不解析该参数）。实测把 `--script res://tests/test_extension.gd` 传给 release exe，它照常加载主菜单、不执行脚本；不加 `--quit-after` 就会一直停在主菜单（第一次因此 60 秒超时）。因此 release 版改为 **真实 UI 流程**验证；`--script` 测试仅适用于编辑器/debug 模板（本次未安装 debug 模板）。

做法：启动最终 exe 时加 `--accessibility always`，Godot 4.8 的 AccessKit 会通过 Windows UI Automation 暴露全部控件；脚本用 Windows PowerShell 的 `UIAutomationClient`（`InvokePattern`/`TogglePattern`）操作，不是坐标点击：

1. 窗口标题 `诺丁汉警长 · 私人局域网版`；UIA 读到“创建房间”按钮 → 调用。
2. 大厅出现：`玩家 1 / 5`、规则选项、`添加电脑玩家`、禁用的`开始游戏`。
3. 勾选：`皇家货物`、`七张手牌`、`随机移除 10 张`；UIA 读到 `本局：皇家货物、七张手牌、随机移除 10 张。可自由组合；开局后不可更改。`
4. 调用`添加电脑玩家`两次 → `玩家  3 / 5（含 2 个电脑）`，`开始游戏` 变为可用。
5. 调用`开始游戏` → 离开大厅进入牌桌；UIA 读到 `第 1 / 9 轮`、`关长：…`、`可选：皇家货物 · 七张手牌 · 随机移除 10 张`、`牌堆 · 121 张` 等。
   - **`牌堆 · 121 张`** 与 core-rules 对“3 人 + Royal Goods(3p 加 6) + hand_size 7 + remove_random 10”的预期一致，说明新规则选项真正传入了 C++ 规则核心。
6. 读取导出进程的模块列表：`ndh_native.windows.template_release.x86_64.dll`（内存 585,728 B）来自 `D:\NDH\dist\standalone\` —— 证明 release exe 加载了 release GDExtension。
7. 关闭窗口，进程正常退出；UIA 日志无 `ERROR/SCRIPT ERROR`。`ui-smoke-release.stderr.log`（133 B）仅有退出时的良性警告：
   `WARNING: 2 ObjectDB instances were leaked at exit (run with --verbose for details).`
   —— 这是 UIA 脚本在牌局活跃时直接 `CloseMainWindow()` 立即结束进程导致的残留对象计数警告，不是运行期错误（`--verbose` 明细未显示异常；主菜单/大厅/牌桌流程无任何 ERROR）。若要无该警告，可让游戏经“离开牌桌→退出游戏”正常走完再关闭。

原始 UIA 证据（`logs/ui-smoke-evidence.txt` 摘录）：

```
table        : OK, 第 1 / 9 轮 visible; NDHGameCore instantiated through GDExtension
deck         : 牌堆 · 121 张 (Royal Goods + 7-card hand + remove 10)
module       : ndh_native.windows.template_release.x86_64.dll <- D:\NDH\dist\standalone\ndh_native.windows.template_release.x86_64.dll
  | 第 1 / 9 轮
  | 可选：皇家货物 · 七张手牌 · 随机移除 10 张
  | 牌堆 · 121 张
  | 游戏开始。 共 9 轮，起始关长 玩家121。 可选规则：皇家货物、七张手牌、随机移除 10 张。
```

> 注：`ui-smoke-evidence.txt` 里的玩家名/关长是每次随机昵称；截图（§7.3）来自另一次 movie 录制，昵称/关长/发牌不同，属正常随机。

### 7.3 实际画面截图（最终 exe 渲染帧）

`dist/standalone/screenshots/` 的三张图不是桌面截屏，而是用**最终导出的 exe 自身**的 `--write-movie` 模式渲染出的 1600×900 原始帧：

```
SheriffLAN.exe --write-movie <tmp>\ui.png --fixed-fps 10 --quit-after 400 --accessibility always --resolution 1600x900
```

同时用同一套 UIA 完成 主菜单→大厅→勾选项→2 电脑→开始游戏 流程，共录 119 帧；挑选：

| 文件 | 来源帧 | 内容 |
|---|---|---|
| `screenshots/01-main-menu.png` | `ui00000020.png` | 主菜单：标题、三张卡样、创建/加入房间、昵称/端口；窗口内容 1600×900 |
| `screenshots/02-lobby-royal-options.png` | `ui00000084.png` | 大厅：`玩家 3 / 5（含 2 个电脑）`；三个规则选项全部打勾；`人数已满足，可以开始游戏。` |
| `screenshots/03-game-table-royal.png` | `ui00000114.png` | 牌桌：`第 1 / 9 轮`、`可选：皇家货物 · 七张手牌 · 随机移除 10 张`、`牌堆 · 121 张`、`你的手牌（上限 7）` 7 张（可见多张皇家货物卡面） |

（普通屏幕 `CopyFromScreen` 抓 OpenGL 窗口时内容区呈黑色，只抓到窗口框；`--write-movie` 走引擎渲染管线，画面真实完整。）

### 7.4 `--headless --quit-after 30` 启动测试

`logs/smoke-headless-release.log`：

```
Godot Engine v4.8.stable.official.6b1d9928d - https://godotengine.org

```

退出码 0，stderr 为空，无 ERROR/SCRIPT ERROR。headless 下主菜单场景、3 个 autoload、全部图片资源与 GDExtension 均初始化成功（无窗口，靠渲染/交互的验证见 §7.2/7.3）。

### 7.5 负向测试：只有 exe、没有 DLL

把最终 exe 单独复制到 `%TEMP%\ndh_export_tpl\exe-only\`（同目录无 `ndh_native*.dll`）：

- headless（`--verbose`）退出码仍 0，但 stderr 出现：
  ```
  ERROR: Condition "!FileAccess::exists(path)" is true. Returning: ERR_FILE_NOT_FOUND
  ERROR: GDExtension dynamic library not found: 'res://ndh_native.gdextension'.
     at: open_library (core/extension/gdextension.cpp:808)
  ERROR: Error loading extension: 'res://ndh_native.gdextension'.
     at: load_extensions (core/extension/gdextension_manager.cpp:339)
  ```
- 窗口化 UIA 流程走到大厅、加满 3 人后点`开始游戏`：仍停在大厅，并显示 **`无法加载规则模块 NDHGameCore`**（UIA 文本已捕获）。
- 记录见 `logs/exe-only-negative-test.txt`；UIA 流程期望失败（脚本退出 1，属预期）。

**结论：exe 与 release DLL 缺一不可，必须同目录一起分发。**（保持两个文件名不变；Godot 导出的 `.gdextension` 按该文件名在同目录加载。）本负向测试已用最终 exe（`c7ef43eb…1f55f`，112,667,080 B）重跑；记录里的 exe sha256 与 `SHA256SUMS.txt` 一致。

### 7.6 最终重导（15:05–15:08）与 UID 缓存问题处理

1. Lead 在 15:05:02 修复了 `game_table.gd::_maybe_show_first_rules()`（`_view` 尚未到达时 `call_deferred` 等待，确保 Royal 局首次规则内容正确），并确认之后不再改运行时脚本。15:05:44 检查运行时文件：最新为 `game_table.gd`（69,114 B），其余脚本/PNG 更早；于是 15:06:00 重导（exe 112,667,080 B，SHA-256 `5644d245…8193`），UIA 全流程仍通过。
2. 首次重导时 `.godot/exported` 里仍是 14:54 生成的旧 scenes 缓存，里面固化了旧的 `game_table.gd` UID（`uid://b17vdf16mcj0q`）；而删除 `.uid` 后 Godot 从 cache 重建的 `game_table.gd.uid` 变成了 `uid://qpgcknpdkjli`。UIA 冒烟能跑通，但 stderr 出现良性警告 `invalid UID ... using text path instead`。再次直接重导 exe 哈希不变、警告仍在。
3. 备份并删除被 `.gitignore` 覆盖的 `.godot/exported` 缓存（`%TEMP%\ndh_export_tpl\godot-exported-backup`）后，15:07:54 重导重新生成了 scenes 缓存，UID 警告消失；最终 exe 大小 112,667,080 B、SHA-256 `c7ef43eb…1f55f`。导出 stdout/stderr 均无警告，Smoke 1/2 通过，UIA 全流程通过，stderr 仅剩 §7.2 所述退出 ObjectDB 警告。
4. 重导后 `.import`（18）与 `.uid`（10）再次生成，已按 lead 指示再次删除；`dist` 中最终 exe 是 15:07:54 版本，未再变更。

> 复现提示：全新克隆首次导出时若日志出现 `Missing .uid file ... re-created from cache` / `invalid UID ... using text path instead`，删除 `game\.godot\exported`（只删这个忽略缓存；或清 `.godot` 但保留 tracked 的 `extension_list.cfg`）后重导即可，像本次一样恢复干净日志。功能上该警告只触发回退文本路径，不影响运行。

## 8. 已知限制 / 注意事项

1. **不是单文件**：PCK 已内嵌进 exe，但 GDExtension DLL 是必需的 sidecar（Godot 不支持从 PCK 加载原生动态库）。分发/压缩请包含 exe + DLL；不要改名/分离。
2. **未签名**：`codesign/enable=false`，无证书。用户首次运行可能见到 Windows SmartScreen/未知发布者提示。可用受信任证书对 exe（以及 DLL）用 `signtool` 签名后重新生成校验值；本任务未做。
3. **无安装器 / 无自动更新**：绿色解压即用；设置与存档在 `%APPDATA%\Godot\app_userdata\诺丁汉警长 · 私人局域网版\`。
4. **仅 Release、仅 x64、仅 Windows**：未安装 debug 模板，`export.ps1` 只做 Release；`--script` 不适用于 release 模板（见 §7.2）。
5. **UIA 冒烟测试依赖中文控件名与桌面会话**：如果以后改了 UI 文案，需同步 `tools/export.ps1` 里的名称/正则，或运行 `-SkipUiSmoke`。UIA 只在 `--accessibility always` 下暴露控件，脚本已自动加该参数。
6. **tests 不随包**：`exclude_filter="tests/*"`；运行时脚本不引用 `tests/`。若想把测试带进 PCK，请改预设后重导。当前 `dist` 内 exe 的 PCK 无 `tests/` 文件。
7. **模板版本必须精确匹配 4.8.stable**（`version.txt` 与编辑器 `4.8.stable.official.6b1d9928d`）；换 Godot 小版本需换对应模板并重导。
8. **图标路径依赖仓库布局**：`../tools/app_icon.ico`（相对 `game/`）。只拷贝 `game/` 单独导出时会找不到图标，请把 ico 放进工程并改 `application/icon`。
9. **模板下载走第三方镜像**：已按 ZIP CRC32 + SHA-256 核对；若重新下载哈希不同请勿使用。完整 tpz 1.26 GiB，本机未保留。
10. **导出时的自动生成元数据**：在全新克隆上首次导出，Godot editor scan 会在 `game/assets/art/**` 生成 `*.png.import`、在 `game/scripts/` 等生成 `*.gd.uid`（本次 18+10 个，另有 tests 的 uid），并刷新 `.godot/` import cache。每次重导都会再生；本次最终导出后已按 lead 指示再次删除 art `.import` 与 scripts `.uid`（备份在 `%TEMP%\ndh_export_tpl\generated-meta-backup\` 为首次版本；后续再生的与首次同名文件内容可能因 UID 重建略有差异）。lead 已把 `*.import`、`*.uid` 加入 `.gitignore`，不会污染 git。游戏运行与已导出的 exe 不依赖仓库里这些文件。
11. **导出期间运行脚本状态**：最终导出 15:07:54；最新运行时文件为 `game/scripts/game_table.gd`（mtime **15:05:02**，69,114 B，含 lead 的 `_maybe_show_first_rules` 等待视图修复）；`bot_brain.gd` 14:57:46；皇家货物卡 PNG 14:50–14:51、其余卡图更早。最终 exe 在 15:07:54 生成，包含上述全部最新运行时内容（并实测 15 种卡规则 + 7 张手牌 + 随机移除 10 张生效，`牌堆 · 121 张`）。导出后未再改运行时脚本。
12. **最终 UIA stderr 的 ObjectDB 警告**：见 §7.2 第 7 条；仅退出清理提示，不是运行错误。
13. **重导前的 UID/scene 缓存提示**：见 §7.6；必要时删除 `game\.godot\exported` 后重导。
14. **多实例共用日志**：编辑器/测试/导出 exe 共用 `%APPDATA%\Godot\app_userdata\诺丁汉警长 · 私人局域网版\logs\godot.log`，并发运行时会轮转覆盖；本任务的验证证据以 `dist/standalone/logs/` 下自己捕获的 stdout/stderr/UIA 为准。
15. **音频/语音**：本次验证在 headless（Dummy 音频）和本机桌面窗口下完成，未做跨机语音/防火墙端到端验收（属别的测试任务）；独立 exe 的窗口与主菜单/牌桌/规则核心已验证。

## 9. 从零复现 / 重新导出步骤

1. **安装模板**：把 §3.1 的 `windows_release_x86_64.exe`、`windows_release_x86_64_console.exe`、`version.txt` 放到 `%APPDATA%\Godot\export_templates\4.8.stable\`；核对 §1 的哈希。
2. **准备原生 DLL**（若 native 源码有改动）：在 `native\` 用 MSVC + SCons 构建 `target=template_release`（`native/custom.py`: `disable_exceptions=False`），确认 `game\bin\windows\ndh_native.windows.template_release.x86_64.dll` 已更新；同时建议保持 debug DLL 可构建（调试运行用）。DLL 有更新时**必须重导**，因为 exe 旁边的 sidecar 会被重新复制。
3. **（可选）重建图标**：按 §4 的 Pillow 片段由 `game/assets/art/app_icon.png` 生成 `tools/app_icon.ico`。
4. **确认版本**：`game/export_presets.cfg` 的 `application/file_version`、`product_version`。
5. **导出 + 验证**：仓库根运行
   `powershell -NoProfile -ExecutionPolicy Bypass -File tools\export.ps1`
   看到 `DONE: D:\NDH\dist\standalone\SheriffLAN.exe (+ ndh_native…dll)`、退出码 0。若 UIA 环节因桌面原因失败，可先 `-SkipUiSmoke` 确认导出本身，再在交互桌面重跑完整验证。
6. **核对**：`Get-Content dist\standalone\logs\verification-release.txt`；`Get-FileHash` 对照 `SHA256SUMS.txt`；看 `screenshots\`（若重新录制，重新截帧替换）。
7. **分发**：压缩整个 `dist\standalone\`（至少必须含 `SheriffLAN.exe` + `ndh_native.windows.template_release.x86_64.dll` + `README.txt` + `SHA256SUMS.txt`；`logs/`、`screenshots/` 可选）。**不要只发 exe**，不要重命名 DLL。
8. **（可选）重新录制截图**：`SheriffLAN.exe --write-movie <tmp>\ui.png --fixed-fps 10 --quit-after 400 --accessibility always --resolution 1600x900` 配合 UIA 操作，取菜单/大厅/牌桌帧。
9. **（可选）签名**：用 `signtool sign /fd sha256 /tr ... /td sha256 /f cert.pfx /p ... SheriffLAN.exe`（以及 DLL），然后重算 `SHA256SUMS.txt`。签名会改变 exe 哈希；当前交付为未签名版本。

## 10. 日志与证据索引

| 文件 | 内容 |
|---|---|
| `dist/standalone/logs/verification-release.txt` | 最终验证汇总（大小/哈希/版本/模板/两条 smoke 结果） |
| `dist/standalone/logs/export-release.log` | 完整 Godot 导出日志（含保存清单；`tests/` 0 条） |
| `dist/standalone/logs/smoke-headless-release.log` | `--headless --quit-after 30` 唯一输出（banner） |
| `dist/standalone/logs/ui-smoke-release.log` / `.stderr.log` | 窗口化 UIA 运行的 stdout/stderr（stderr 133 B，仅退出 ObjectDB 警告，见 §7.2） |
| `dist/standalone/logs/ui-smoke-evidence.txt` | UIA 关键文本（轮次、可选规则、牌堆 121、加载模块） |
| `dist/standalone/logs/exe-only-negative-test.txt` | 只复制 exe 的负向测试（GDExtension 缺失、NDHGameCore 报错） |
| `dist/standalone/logs/exe-icon.png` | 最终 exe 提取图标（32×32） |
| `dist/standalone/screenshots/*.png` | 最终 exe 的 `--write-movie` 真实渲染帧（主菜单/大厅/牌桌） |
| `dist/standalone/README.txt` | 给玩家/分发者的启动说明与校验值 |

## 11. 本次变更范围

- 新建/修改（导出相关）：`game/export_presets.cfg`、`tools/export.ps1`、`tools/app_icon.ico`、`tools/export-notes.md`、`dist/standalone/**`。
- 本机 `%APPDATA%\Godot\export_templates\4.8.stable\` 安装 3 个模板文件。
- 删除导出时 Godot 自动生成的 `game/assets/art/**/*.png.import`（18）与 `game/scripts/*.gd.uid`（10）；未触碰原有 tracked 的 `*.uid`（如 `ndh_native.gdextension.uid`、`tests/test_extension.gd.uid`）。
- 最终收尾：按 lead 要求用 15:05:02 的最终 `game_table.gd` 重导（15:06 一次；清 `.godot/exported` 缓存后 15:07:54 最终一次）；更新 `SHA256SUMS.txt`、`README.txt`、`logs/`、`screenshots/` 与本文；再次删除再生的 18 个 `.import` + 10 个 `.uid`。`.godot/exported`（忽略缓存）被重建；`.godot/imported` 等忽略缓存有刷新。
- 未修改：`game/scripts/**`、`game/scenes/**`、`game/assets/art/**` 的 PNG 内容、`game/project.godot`、`game/ndh_native.gdextension`、`native/**`、`README.md`、`docs/**`。未 commit/push。

## 12. v1.2.0 重新导出与验证（2026-12-19 16:55）

### 12.1 产物

| 项目 | 值 |
|---|---|
| 导出时间 | 2026-12-19 16:55:47 +08:00（Asia/Shanghai） |
| 版本资源 | FileVersion/ProductVersion **1.2.0.0**；ProductName `SheriffLAN`；CompanyName `NDH Private LAN` |
| `dist/standalone/SheriffLAN.exe` | **112,798,432 B**；SHA-256 `837aa67f2d8e33173da732559b1a1cacd1172344215309c59cef724f74a32d79` |
| release DLL | **555,008 B**；SHA-256 `3c5d957d18218b59dc591ee5f2212691484a7cffde52099d334def26446ee120` |
| exe + DLL | **113,353,440 B** |
| 内嵌 PCK | 是（`binary_format/embed_pck=true`） |
| 模板 | 官方 4.8.stable `windows_release_x86_64.exe`（未变） |
| 验证日志 | `dist/standalone/logs/verification-release.txt` 等 |

### 12.2 自动验证结果

- `--headless --quit-after 30` 退出码 0，无错误；仅有缺失 `.uid` 的文件系统重建提示（见下）。
- **窗口 UIA（`--accessibility always`）**：首次启动时检测到 9 页新手教学遮罩，并成功通过 UIA 点击“跳过”；随后：
  `创建房间` → 勾选 `皇家货物` / `七张手牌` / `随机移除 10 张`（摘要匹配）→ `添加电脑玩家` ×2（3/5，含 2 电脑）→ `开始游戏` → 牌桌出现（`第 1 / 9 轮`、`牌堆 · 121 张`）→ 确认加载 `ndh_native.windows.template_release.x86_64.dll`。
- 这同时验证了 v1.2 的**首次教学自动弹出 + 跳过**路径与主菜单/大厅（ScrollContainer/房间密码/准备）在新导出中可被 UIA 操作；房主 + 2 电脑自动 ready，开始按钮直接可用。
- 说明：UIA 启动的独立 exe 与编辑器共用 `%APPDATA%\Godot\app_userdata\诺丁汉警长 · 私人局域网版` 用户目录；导出验证会写入 `tutorial_seen.cfg`/`tutorial_seen_v2`/`tips_seen_v1` 与临时 `host_session.json`。发布前已删除这些验证残留，保证玩家首次启动仍会看到教学。
- Godot 导出时对 `display_options.gd`/`ui_kit.gd` 报 “Missing .uid file … re-created from cache”；导出结束后生成的 69 个 `.uid` 与 18 个 `.import` 已按 v1.1 约定清理（它们本来就被 `.gitignore` 忽略）。PCK 已构建完成；运行时 `uid://` 找不到时会回退文本路径（仅有 warning，功能正常）。

### 12.3 v1.2 验证流水

- C++：`checks=8905 failures=0`。
- 无界面回归：**27 passed, 0 failed, 157.9 s**（21 单进程 + 6 多进程；含 `net_v12_room_resume` 5 场景与 `resume_ui_e2e`）。
- 窗口截图：v1.2 共 18 张（01–18）；新增 14–18 = 设置、教学 2 页、战绩、语音设置；`docs/images/` 同步 15 张。
- 独立 exe 与 release DLL 重新生成并完成上述 UIA 验证。
- 真实双机 + 真实麦克风仍需按 `docs/two-machine-test.md` 人工验收；未实现观战/中途加入/房主迁移/Promo 卡（详见 README 当前限制）。
