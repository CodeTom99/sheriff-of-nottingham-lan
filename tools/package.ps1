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
if (Test-Path (Join-Path $root 'THIRD_PARTY_NOTICES.md')) {
	Copy-Item (Join-Path $root 'THIRD_PARTY_NOTICES.md') (Join-Path $distDir 'THIRD_PARTY_NOTICES.md') -Force
}
if (Test-Path (Join-Path $root 'docs')) {
	Copy-Item (Join-Path $root 'docs') (Join-Path $distDir 'docs') -Recurse -Force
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
4. 3–5 人到齐后，房主点“开始游戏”。
5. 语音：牌桌内按住 V 或按住“按住说话”按钮；建议戴耳机。

其他：
- 第一次创建房间时 Windows 防火墙会询问，请允许“专用网络”。
- 同一局域网、同一端口；默认端口 24567。
- 仅供朋友间私人游玩，请勿公开传播、上传或商用。
- 详细规则和限制见 README.md 与 docs 目录。
'@
Set-Content -Path (Join-Path $distDir '使用说明.txt') -Value $quickGuide -Encoding UTF8

if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
Compress-Archive -Path $distDir -DestinationPath $zipPath -CompressionLevel Optimal
Write-Host "Built: $distDir"
Write-Host "Zip:   $zipPath"
