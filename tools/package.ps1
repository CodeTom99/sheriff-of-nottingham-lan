#requires -Version 5.1
<#
.SYNOPSIS
Build the portable friend-distribution folder for the private LAN game.

.DESCRIPTION
Copies the Godot project, the native extension, the Godot 4.8 launcher binary
and documentation into dist\SheriffLAN, then produces dist\SheriffLAN.zip.
The game folder is intentionally shipped with its .godot cache because the
GDExtension must be registered. Card art is loaded directly from PNG files, so
replacing a card image does not require re-importing anything.
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$gameSource = Join-Path $root 'game'
$godotDir = Join-Path $root 'tools\godot'
$godotExe = Join-Path $godotDir 'Godot_v4.8-stable_win64.exe'
$distRoot = Join-Path $root 'dist'
$distDir = Join-Path $distRoot 'SheriffLAN'
$zipPath = Join-Path $distRoot 'SheriffLAN.zip'

if (-not (Test-Path $godotExe)) { throw "Godot executable not found: $godotExe" }
if (-not (Test-Path (Join-Path $gameSource 'bin\windows\ndh_native.windows.template_debug.x86_64.dll'))) {
	throw 'Native extension DLL not found. Build native first.'
}

if (Test-Path $distDir) { Remove-Item $distDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $distDir | Out-Null

# Copy the Godot project (excluding developer tests).
robocopy $gameSource (Join-Path $distDir 'game') /E /XD tests /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy game failed with exit code $LASTEXITCODE" }
# These linker outputs are only needed while building, not at runtime.
Get-ChildItem (Join-Path $distDir 'game\bin\windows') -File -ErrorAction SilentlyContinue |
	Where-Object { $_.Extension -in '.lib', '.exp' } | Remove-Item -Force

Copy-Item $godotExe (Join-Path $distDir 'Godot_v4.8-stable_win64.exe') -Force
Copy-Item (Join-Path $root 'README.md') (Join-Path $distDir 'README.md') -Force
if (Test-Path (Join-Path $root 'CHANGELOG.md')) {
	Copy-Item (Join-Path $root 'CHANGELOG.md') (Join-Path $distDir 'CHANGELOG.md') -Force
}
if (Test-Path (Join-Path $root 'THIRD_PARTY_NOTICES.md')) {
	Copy-Item (Join-Path $root 'THIRD_PARTY_NOTICES.md') (Join-Path $distDir 'THIRD_PARTY_NOTICES.md') -Force
}
if (Test-Path (Join-Path $root 'docs')) {
	Copy-Item (Join-Path $root 'docs') (Join-Path $distDir 'docs') -Recurse -Force
}
if (Test-Path (Join-Path $root 'tools\export-notes.md')) {
	New-Item -ItemType Directory -Force -Path (Join-Path $distDir 'tools') | Out-Null
	Copy-Item (Join-Path $root 'tools\export-notes.md') (Join-Path $distDir 'tools\export-notes.md') -Force
}
if (Test-Path (Join-Path $root 'tools\godot-LICENSE.txt')) {
	Copy-Item (Join-Path $root 'tools\godot-LICENSE.txt') (Join-Path $distDir 'Godot-LICENSE.txt') -Force
}

$launcher = @'
@echo off
cd /d "%~dp0"
start "" "Godot_v4.8-stable_win64.exe" --path "game"
'@
Set-Content -Path (Join-Path $distDir '启动游戏.bat') -Value $launcher -Encoding Ascii

$quickGuide = @'
诺丁汉警长 · 私人局域网版 —— 使用说明

1. 双击“启动游戏.bat”。
2. 房主：填昵称 → 点“创建房间” → 把大厅显示的 IP 和端口告诉朋友。
3. 朋友：填昵称、房主 IP、相同端口 → 点“加入房间”。
4. 3–5 席到齐后，房主点“开始游戏”。
   单人玩：房主在“电脑玩家”里选难度并添加 2–4 个电脑，再开始。
5. 房主可在“规则选项”启用：皇家货物 / 七张手牌 / 随机移除 10 张 / 行动限时（30–120 秒）。
6. 语音：牌桌内按住 V 或按住“按住说话”按钮；建议戴耳机。电脑玩家不参与语音。
7. 掉线：同一客户端进程会在 60 秒内自动重连，房主端自动暂停并显示“等待重连”；房主也可随时点顶部“暂停游戏/继续游戏”。
8. 规则：主菜单右下角“玩法速查”或牌桌右上角“规则”；首次进入牌桌会自动弹出一次。

其他：
- 第一次创建房间时 Windows 防火墙会询问，请允许“专用网络”。
- 同一局域网、同一端口；默认端口 24567。
- 大厅最多 5 席（含电脑）。设置只在开局前修改，开局后不可改。
- 断线重连令牌在客户端进程内存中；关闭游戏/杀进程后不能自动坐回原座位，只能等回到大厅后重新加入。
- 仅供朋友间私人游玩，请勿公开传播、上传或商用。
- 详细规则和限制见 README.md 与 docs 目录。
'@
Set-Content -Path (Join-Path $distDir '使用说明.txt') -Value $quickGuide -Encoding UTF8

if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
Compress-Archive -Path $distDir -DestinationPath $zipPath -CompressionLevel Optimal
Write-Host "Built: $distDir"
Write-Host "Zip:   $zipPath"
