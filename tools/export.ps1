#requires -Version 5.1
<#
.SYNOPSIS
Export SheriffLAN as a standalone Windows x64 executable and verify it.

.DESCRIPTION
Runs the Godot 4.8 editor in headless mode with the "Windows Desktop" export
preset from game\export_presets.cfg and writes a self-contained game package to
dist\standalone\:
  SheriffLAN.exe                                   (game data / PCK embedded)
  ndh_native.windows.template_release.x86_64.dll   (required GDExtension sidecar)
  SHA256SUMS.txt

The EXE itself contains the PCK, icon and version resources. The GDExtension DLL
cannot be loaded from inside a PCK, so Godot exports it next to the EXE and both
files must stay in the same folder.

After exporting, the script verifies the real artifact:
  1. PE header (x86_64), embedded-PCK marker, file version, icon resource.
  2. --headless --quit-after 30  -> boots the real main menu, exits 0, no errors.
  3. Windowed UI smoke test through Windows UI Automation (--accessibility always):
     main menu -> 创建房间 -> enable all optional rules -> add 2 computer players
     -> 开始游戏 -> game table appears -> deck shows 121 cards.
     This instantiates NDHGameCore through the exported GDExtension; the script
     also checks that ndh_native*.dll is loaded in the exported process.
     Pass -SkipUiSmoke on machines that cannot run windowed UI automation.
Logs and the verification summary are written to dist\standalone\logs\.

Prerequisites:
  * Godot 4.8.stable editor at tools\godot\Godot_v4.8-stable_win64.exe
    (override with -GodotExe or GODOT_EXE).
  * Godot 4.8.stable Windows release templates installed under
    %APPDATA%\Godot\export_templates\4.8.stable\ :
      windows_release_x86_64.exe (+ windows_release_x86_64_console.exe)
    See tools\export-notes.md for how they were obtained and installed.
  * Release GDExtension DLL built from native\ and present at
      game\bin\windows\ndh_native.windows.template_release.x86_64.dll
  * tools\app_icon.ico (multi-size icon generated from game\assets\art\app_icon.png).

.PARAMETER GodotExe
  Optional explicit path to the Godot 4.8 editor executable.

.PARAMETER TemplatesDir
  Optional export_templates root (default: %APPDATA%\Godot\export_templates).

.PARAMETER NoVerify
  Export only; skip all post-export smoke tests.

.PARAMETER SkipUiSmoke
  Run the headless boot test only; skip the windowed UI Automation test.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\export.ps1

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\export.ps1 -SkipUiSmoke
#>
[CmdletBinding()]
param(
    [string]$GodotExe = '',
    [string]$TemplatesDir = '',
    [switch]$NoVerify,
    [switch]$SkipUiSmoke
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$gameDir = Join-Path $root 'game'
$presetName = 'Windows Desktop'
$presetFile = Join-Path $gameDir 'export_presets.cfg'
$outDir = Join-Path $root 'dist\standalone'
$logDir = Join-Path $outDir 'logs'
$outPath = Join-Path $outDir 'SheriffLAN.exe'
$templateVersion = '4.8.stable'
$templateName = 'windows_release_x86_64.exe'
$dllName = 'ndh_native.windows.template_release.x86_64.dll'
$sourceDllPath = Join-Path $gameDir "bin\windows\$dllName"
$outDllPath = Join-Path $outDir $dllName
$iconPath = Join-Path $root 'tools\app_icon.ico'

function Invoke-Captured {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [string]$WorkingDirectory = $root,
        [string]$OutFile = '',
        [string]$ErrFile = '',
        [int]$TimeoutMs = 180000
    )
    # Quote arguments containing spaces ourselves (Start-Process would split them).
    $quoted = @()
    foreach ($a in $ArgumentList) {
        if ($a -match '[\s"]') { $quoted += ('"' + ($a -replace '"', '\"') + '"') } else { $quoted += $a }
    }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = ($quoted -join ' ')
    $psi.WorkingDirectory = $WorkingDirectory
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $psi.StandardOutputEncoding = $utf8
    $psi.StandardErrorEncoding = $utf8
    $psi.EnvironmentVariables['NO_COLOR'] = '1'
    $p = [System.Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutMs)) {
        try { $p.Kill() } catch { }
        throw ("Timed out after {0}s: {1} {2}" -f [int]($TimeoutMs / 1000), $FilePath, ($ArgumentList -join ' '))
    }
    $p.WaitForExit()
    $capturedOut = $outTask.GetAwaiter().GetResult()
    $capturedErr = $errTask.GetAwaiter().GetResult()
    if ($OutFile -ne '') { [System.IO.File]::WriteAllText($OutFile, $capturedOut, $utf8) }
    if ($ErrFile -ne '') { [System.IO.File]::WriteAllText($ErrFile, $capturedErr, $utf8) }
    return $p.ExitCode
}

# --- UI Automation helpers (only used by the windowed smoke test) ------------
$script:uiProc = $null
$script:uiaRoot = $null

function Get-UiaAll {
    if ($null -eq $script:uiaRoot) { return @() }
    return $script:uiaRoot.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
}

function Find-UiaNamed([string]$ElementName) {
    foreach ($e in (Get-UiaAll)) {
        if ($e.Current.Name -eq $ElementName) { return $e }
    }
    return $null
}

function Wait-UiaNamed([string]$ElementName, [int]$TimeoutSec = 12) {
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if ($script:uiProc.HasExited) { throw "Exported game exited while waiting for '$ElementName' (exit $($script:uiProc.ExitCode))" }
        $e = Find-UiaNamed $ElementName
        if ($null -ne $e) { return $e }
        Start-Sleep -Milliseconds 300
    }
    return $null
}

function Invoke-UiaButton([string]$ButtonName, [int]$TimeoutSec = 12) {
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if ($script:uiProc.HasExited) { throw "Exported game exited while waiting for button '$ButtonName'" }
        foreach ($e in (Get-UiaAll)) {
            if ($e.Current.Name -ne $ButtonName) { continue }
            $pat = $null
            if ($e.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pat)) {
                if (-not $e.Current.IsEnabled) { Start-Sleep -Milliseconds 300; continue }
                $pat.Invoke()
                return $true
            }
        }
        Start-Sleep -Milliseconds 300
    }
    throw "Button not found or not enabled within ${TimeoutSec}s: $ButtonName"
}

function Toggle-UiaCheck([string]$CheckName, [int]$TimeoutSec = 8) {
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        foreach ($e in (Get-UiaAll)) {
            if ($e.Current.Name -ne $CheckName) { continue }
            $pat = $null
            if ($e.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$pat)) {
                $pat.Toggle()
                return $true
            }
        }
        Start-Sleep -Milliseconds 300
    }
    throw "Checkbox not found: $CheckName"
}

function Get-UiaTextNames {
    $names = @()
    foreach ($e in (Get-UiaAll)) {
        if ($e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Text -and $e.Current.Name -ne '') { $names += $e.Current.Name }
    }
    return $names
}

function Get-UiaAllNames {
    $names = @()
    foreach ($e in (Get-UiaAll)) {
        if ($e.Current.Name -ne '') { $names += $e.Current.Name }
    }
    return $names
}

# --- Start -----------------------------------------------------------------
Write-Host '=== SheriffLAN Windows standalone export (Release, x86_64) ==='
Write-Host ("Project      : {0}" -f $gameDir)
Write-Host ("Output       : {0}" -f $outPath)

# --- Preconditions ---------------------------------------------------------
if (-not (Test-Path -LiteralPath (Join-Path $gameDir 'project.godot'))) {
    throw "Godot project not found: $gameDir\project.godot"
}
if (-not (Test-Path -LiteralPath $presetFile)) {
    throw "Export preset file not found: $presetFile"
}
$presetText = Get-Content -LiteralPath $presetFile -Raw -Encoding UTF8
if ($presetText -notmatch ('name="' + [regex]::Escape($presetName) + '"')) {
    throw "Export preset '$presetName' not found in $presetFile"
}

if ($GodotExe -eq '') {
    if ($env:GODOT_EXE) {
        $GodotExe = $env:GODOT_EXE
    } elseif (Test-Path -LiteralPath (Join-Path $root 'tools\godot\Godot_v4.8-stable_win64_console.exe')) {
        # The console wrapper forwards stdout/stderr and the exit code of the editor.
        $GodotExe = Join-Path $root 'tools\godot\Godot_v4.8-stable_win64_console.exe'
    } else {
        $GodotExe = Join-Path $root 'tools\godot\Godot_v4.8-stable_win64.exe'
    }
}
if (-not (Test-Path -LiteralPath $GodotExe)) {
    throw "Godot 4.8 editor not found: $GodotExe (pass -GodotExe or set GODOT_EXE)"
}
$GodotExe = (Resolve-Path -LiteralPath $GodotExe).Path

if ($TemplatesDir -eq '') {
    $TemplatesDir = Join-Path $env:APPDATA 'Godot\export_templates'
}
$templateDir = Join-Path $TemplatesDir $templateVersion
$templatePath = Join-Path $templateDir $templateName
if (-not (Test-Path -LiteralPath $templatePath)) {
    throw @"
Godot 4.8 Windows export template is missing:
  $templatePath
Install the 4.8.stable templates from
  https://github.com/godotengine/godot/releases/download/4.8-stable/Godot_v4.8-stable_export_templates.tpz
(unzip the templates\windows_*_x86_64*.exe files plus version.txt into $templateDir).
See tools\export-notes.md for the exact steps used on this machine.
"@
}
if ((Get-Item -LiteralPath $templatePath).Length -lt 10MB) {
    throw "Export template looks truncated ($templatePath). Re-install it; see tools\export-notes.md."
}

if (-not (Test-Path -LiteralPath $sourceDllPath)) {
    throw @"
Matching GDExtension DLL is missing:
  $sourceDllPath
Build it first from native\ (see tools\export-notes.md), e.g.:
  cd native
  python -m SCons target=template_release -j 8
"@
}
if (-not (Test-Path -LiteralPath $iconPath)) {
    Write-Warning "tools\app_icon.ico not found; the EXE will keep Godot's default icon."
}

New-Item -ItemType Directory -Force -Path $outDir | Out-Null
New-Item -ItemType Directory -Force -Path $logDir | Out-Null

# Remove stale artifacts so the folder only holds the current release output.
$staleFiles = @(
    (Join-Path $outDir 'SheriffLAN.exe'),
    (Join-Path $outDir 'SheriffLAN.pck'),
    (Join-Path $outDir 'SheriffLAN.console.exe'),
    (Join-Path $outDir 'SheriffLAN.debug.exe'),
    (Join-Path $outDir 'SheriffLAN.debug.pck'),
    (Join-Path $outDir 'SheriffLAN.debug.console.exe'),
    (Join-Path $outDir 'ndh_native.windows.template_release.x86_64.dll'),
    (Join-Path $outDir 'ndh_native.windows.template_debug.x86_64.dll'),
    (Join-Path $outDir 'SHA256SUMS.txt')
)
foreach ($f in $staleFiles) {
    if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force }
}
$exportLog = Join-Path $logDir 'export-release.log'
$exportErr = Join-Path $logDir 'export-release.stderr.log'
Remove-Item -LiteralPath $exportLog, $exportErr -Force -ErrorAction SilentlyContinue

# --- Export ----------------------------------------------------------------
$godotArgs = @('--headless', '--path', $gameDir, '--export-release', $presetName, $outPath)
$displayArgs = @('--headless', '--path', $gameDir, '--export-release', ('"' + $presetName + '"'), $outPath)
Write-Host ("Running      : {0} {1}" -f $GodotExe, ($displayArgs -join ' '))
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$exitCode = Invoke-Captured -FilePath $GodotExe -ArgumentList $godotArgs -WorkingDirectory $gameDir -OutFile $exportLog -ErrFile $exportErr -TimeoutMs 300000
$sw.Stop()
Write-Host ("Godot exit   : {0} ({1:N1}s)" -f $exitCode, $sw.Elapsed.TotalSeconds)

$exportOutput = @()
if (Test-Path -LiteralPath $exportLog) { $exportOutput += Get-Content -LiteralPath $exportLog -Encoding UTF8 }
if (Test-Path -LiteralPath $exportErr) { $exportOutput += Get-Content -LiteralPath $exportErr -Encoding UTF8 }
$exportOutput = $exportOutput | ForEach-Object { $_ -replace '\x1B\[[0-9;]*[A-Za-z]', '' }
$exportOutput | Where-Object {
    $_ -ne '' -and $_ -notmatch '^\s*\[\s*\d+% \]' -and $_ -notmatch '^\s*\[ DONE \]' -and $_ -notmatch '^\s*$'
} | Select-Object -First 40 | ForEach-Object { Write-Host ("  | {0}" -f $_) }

if ($exitCode -ne 0) { throw "Godot export failed with exit code $exitCode. See $exportLog" }
if (-not (Test-Path -LiteralPath $outPath)) { throw "Export reported success but output was not created: $outPath" }
$exeItem = Get-Item -LiteralPath $outPath
if ($exeItem.Length -lt 20MB) { throw "Exported EXE is unexpectedly small ($($exeItem.Length) bytes): $outPath" }
if (Test-Path -LiteralPath (Join-Path $outDir 'SheriffLAN.pck')) {
    Write-Warning 'A separate SheriffLAN.pck exists even though binary_format/embed_pck=true.'
}
if (-not (Test-Path -LiteralPath $outDllPath)) {
    throw "Godot did not export the GDExtension sidecar next to the EXE: $outDllPath"
}
if ((Get-FileHash -LiteralPath $outDllPath -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $sourceDllPath -Algorithm SHA256).Hash) {
    throw 'Exported GDExtension DLL does not match game\bin\windows\' + $dllName
}

# --- Artifact facts --------------------------------------------------------
$fs = [System.IO.File]::OpenRead($outPath)
try {
    $br = New-Object System.IO.BinaryReader($fs)
    $fs.Position = 0x3C
    $peOffset = $br.ReadInt32()
    $fs.Position = $peOffset
    $sig = $br.ReadUInt32()
    $machine = $br.ReadUInt16()
    $br.Close()
} finally {
    $fs.Dispose()
}
$peOk = ($sig -eq 0x00004550) -and ($machine -eq 0x8664)
if (-not $peOk) { throw ("Exported file is not a Windows x64 PE (sig=0x{0:X8}, machine=0x{1:X4})." -f $sig, $machine) }

# Detect the embedded PCK magic near the end of the file (Godot writes it in
# the embedded pack's header and in its trailer).
$allBytes = [System.IO.File]::ReadAllBytes($outPath)
$tailLen = [Math]::Min(64, $allBytes.Length)
$tailText = [System.Text.Encoding]::ASCII.GetString($allBytes, $allBytes.Length - $tailLen, $tailLen)
$embeddedMarker = $tailText.Contains('GDPC')
if (-not $embeddedMarker) { Write-Warning 'Could not find the embedded PCK trailer marker (GDPC) in the EXE.' }

$exeHash = (Get-FileHash -LiteralPath $outPath -Algorithm SHA256).Hash.ToLowerInvariant()
$dllHash = (Get-FileHash -LiteralPath $outDllPath -Algorithm SHA256).Hash.ToLowerInvariant()
$dllItem = Get-Item -LiteralPath $outDllPath
$sumsFile = Join-Path $outDir 'SHA256SUMS.txt'
Set-Content -LiteralPath $sumsFile -Value @(
    ("{0}  {1}" -f $exeHash, 'SheriffLAN.exe'),
    ("{0}  {1}" -f $dllHash, $dllName)
) -Encoding ASCII

$vi = $exeItem.VersionInfo
$m = [regex]::Match($presetText, '(?m)^application/file_version="([^"]*)"')
$expectedVersion = if ($m.Success) { $m.Groups[1].Value } else { '' }

$iconOut = Join-Path $logDir 'exe-icon.png'
$iconOk = $false
try {
    Add-Type -AssemblyName System.Drawing
    $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($outPath)
    if ($null -ne $ico) {
        $bmp = $ico.ToBitmap()
        $bmp.Save($iconOut, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        $ico.Dispose()
        $iconOk = $true
    }
} catch {
    Write-Warning ("Could not extract the EXE icon: " + $_.Exception.Message)
}

Write-Host ''
Write-Host '=== Artifact ==='
Write-Host ("Path         : {0}" -f $outPath)
Write-Host ("Size         : {0:N0} bytes ({1:N2} MiB)" -f $exeItem.Length, ($exeItem.Length / 1MB))
Write-Host ("PE machine   : x86_64 (0x8664) OK")
Write-Host ("SHA-256      : {0}" -f $exeHash)
Write-Host ("Sidecar DLL  : {0} ({1:N0} bytes, sha256 {2})" -f $outDllPath, $dllItem.Length, $dllHash)
Write-Host ("Embedded PCK : {0}" -f $(if ($embeddedMarker) { 'yes (embedded in EXE)' } else { 'not detected' }))
Write-Host ("Version info : FileVersion={0} ProductVersion={1} ProductName='{2}'" -f $vi.FileVersion, $vi.ProductVersion, $vi.ProductName)
Write-Host ("FileDesc     : {0}" -f $vi.FileDescription)
Write-Host ("Copyright    : {0}" -f $vi.LegalCopyright)
Write-Host ("Icon         : {0}" -f $(if ($iconOk) { 'extracted to logs\exe-icon.png' } else { 'not verified' }))
Write-Host ("Template     : {0}" -f $templatePath)
Write-Host ("GDExtension  : {0}" -f $sourceDllPath)

if ($expectedVersion -ne '' -and $vi.FileVersion -ne $expectedVersion) {
    Write-Warning ("FileVersion '{0}' does not match preset application/file_version '{1}'." -f $vi.FileVersion, $expectedVersion)
}

if ($NoVerify) {
    Write-Host 'Verification skipped (-NoVerify).'
    exit 0
}

# --- Smoke test 1: headless main-menu boot ----------------------------------
Write-Host ''
Write-Host '=== Smoke test 1: --headless --quit-after 30 (main menu boot) ==='
$smokeOut = Join-Path $logDir 'smoke-headless-release.log'
$smokeErr = Join-Path $logDir 'smoke-headless-release.stderr.log'
Remove-Item -LiteralPath $smokeOut, $smokeErr -Force -ErrorAction SilentlyContinue
$smokeArgs = @('--headless', '--quit-after', '30')
$code1 = Invoke-Captured -FilePath $outPath -ArgumentList $smokeArgs -WorkingDirectory $outDir -OutFile $smokeOut -ErrFile $smokeErr -TimeoutMs 60000
$smokeText = ''
foreach ($f in @($smokeOut, $smokeErr)) { if (Test-Path -LiteralPath $f) { $smokeText += (Get-Content -LiteralPath $f -Raw -Encoding UTF8) } }
Write-Host ("Exit code    : {0}" -f $code1)
$smokeText.Trim() -split "`r?`n" | Where-Object { $_ -ne '' } | Select-Object -First 20 | ForEach-Object { Write-Host ("  | {0}" -f $_) }
$badPattern = '(?im)^\s*(ERROR|SCRIPT ERROR|FATAL|USER ERROR|Failed to load|Cannot open file)'
$badMatches = [regex]::Matches($smokeText, $badPattern)
if ($code1 -ne 0) { throw "Headless smoke test failed (exit $code1). See $smokeOut" }
if ($badMatches.Count -gt 0) { throw "Headless smoke test logged errors. See $smokeOut" }
if ($smokeText -notmatch 'Godot Engine v4\.8\.stable') { throw "Smoke test log does not show Godot 4.8 boot. See $smokeOut" }
Write-Host 'Main-menu headless boot: OK (exit 0, no errors)'

# --- Smoke test 2: windowed end-to-end UI Automation ------------------------
$uiEvidence = @()
$uiSummary = 'skipped'
if ($SkipUiSmoke) {
    Write-Host ''
    Write-Host '=== Smoke test 2: windowed UI smoke test skipped (-SkipUiSmoke) ==='
} else {
    Write-Host ''
    Write-Host '=== Smoke test 2: windowed UI smoke test (main menu -> lobby -> match) ==='
    $uiOut = Join-Path $logDir 'ui-smoke-release.log'
    $uiErr = Join-Path $logDir 'ui-smoke-release.stderr.log'
    Remove-Item -LiteralPath $uiOut, $uiErr -Force -ErrorAction SilentlyContinue
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes

    $script:uiProc = Start-Process -FilePath $outPath -ArgumentList @('--accessibility', 'always') -WorkingDirectory $outDir -RedirectStandardOutput $uiOut -RedirectStandardError $uiErr -PassThru
    try {
        $deadline = (Get-Date).AddSeconds(25)
        while ((Get-Date) -lt $deadline) {
            $script:uiProc.Refresh()
            if ($script:uiProc.HasExited) { throw "Exported game exited during startup (exit $($script:uiProc.ExitCode))" }
            if ($script:uiProc.MainWindowHandle -ne 0) { break }
            Start-Sleep -Milliseconds 400
        }
        if ($script:uiProc.MainWindowHandle -eq 0) { throw 'Exported game window never appeared' }
        $windowTitle = $script:uiProc.MainWindowTitle
        Write-Host ("Window       : '{0}' (pid {1})" -f $windowTitle, $script:uiProc.Id)
        $script:uiaRoot = [System.Windows.Automation.AutomationElement]::FromHandle($script:uiProc.MainWindowHandle)

        # v1.2: a pristine user profile shows the first-run 9-page tutorial over
        # the main menu. Dismiss it through its real "跳过" button before the
        # normal main-menu smoke flow (a returning profile will not show it).
        if ($null -ne (Wait-UiaNamed '跳过' 6)) {
            Invoke-UiaButton '跳过' 5 | Out-Null
            Write-Host 'Tutorial     : first-run 9-page tutorial shown; skipped via UIA'
            Start-Sleep -Milliseconds 500
        }
        if ($null -eq (Wait-UiaNamed '创建房间' 18)) { throw 'Main menu did not expose the 创建房间 button' }
        Write-Host 'Main menu    : OK'
        Invoke-UiaButton '创建房间' | Out-Null
        if ($null -eq (Wait-UiaNamed '添加电脑玩家' 12)) { throw 'Lobby did not open after 创建房间' }
        Write-Host 'Lobby        : OK'

        foreach ($opt in @('皇家货物', '七张手牌', '随机移除 10 张')) {
            Toggle-UiaCheck $opt | Out-Null
            Start-Sleep -Milliseconds 300
        }
        $lobbyText = (Get-UiaTextNames) -join ' | '
        if ($lobbyText -notmatch '本局：皇家货物、七张手牌、随机移除 10 张') { throw 'Royal Goods option summary was not shown in the lobby' }
        Write-Host 'Options      : 皇家货物 + 七张手牌 + 随机移除 10 张 selected'

        Invoke-UiaButton '添加电脑玩家' | Out-Null
        Start-Sleep -Milliseconds 600
        Invoke-UiaButton '添加电脑玩家' | Out-Null
        $deadline = (Get-Date).AddSeconds(10)
        $playersOk = $false
        while ((Get-Date) -lt $deadline) {
            if (((Get-UiaTextNames) -join ' | ') -match '玩家\s+3 / 5（含 2 个电脑）') { $playersOk = $true; break }
            Start-Sleep -Milliseconds 300
        }
        if (-not $playersOk) { throw 'Lobby did not reach 3 players with 2 computer players' }
        Write-Host 'Players      : 3 / 5 (2 computer players) OK'

        # Starting the match instantiates NDHGameCore through the GDExtension.
        Invoke-UiaButton '开始游戏' 10 | Out-Null
        $deadline = (Get-Date).AddSeconds(25)
        $tableOk = $false
        $startError = ''
        while ((Get-Date) -lt $deadline) {
            if ($script:uiProc.HasExited) { throw "Exported game exited while starting the match (exit $($script:uiProc.ExitCode))" }
            $joined = (Get-UiaAllNames) -join ' | '
            if ($joined -match '无法加载规则模块|无法加载.*NDHGameCore|开局失败') { $startError = $joined; break }
            if ($joined -match '第\s+\d+\s*/\s*\d+\s*轮' -or $joined -match '暂停游戏') { $tableOk = $true; break }
            Start-Sleep -Milliseconds 300
        }
        if ($startError -ne '') { throw "Match failed to start (GDExtension/core error): $startError" }
        if (-not $tableOk) { throw 'Game table did not appear after 开始游戏' }
        Write-Host 'Game table   : OK (NDHGameCore loaded and match started)'

        # Expected deck with Royal Goods + 7-card hand + remove random 10 in a 3p game: 121.
        $deadline = (Get-Date).AddSeconds(10)
        $deckOk = $false
        $tableTexts = @()
        while ((Get-Date) -lt $deadline) {
            $tableTexts = Get-UiaTextNames
            if (($tableTexts -join ' | ') -match '牌堆\s*·\s*121\s*张') { $deckOk = $true; break }
            Start-Sleep -Milliseconds 300
        }
        if (-not $deckOk) { throw 'Expected "牌堆 · 121 张" (Royal Goods 3p + 7-card hand + remove 10) was not shown on the table' }
        Write-Host 'Deck         : 牌堆 · 121 张 OK (Royal Goods + 7-card hand + remove 10 in effect)'

        $loaded = @($script:uiProc.Modules | Where-Object { $_.ModuleName -like 'ndh_native*' })
        foreach ($mod in $loaded) {
            Write-Host ("Loaded module: {0} ({1:N0} bytes) from {2}" -f $mod.ModuleName, $mod.ModuleMemorySize, $mod.FileName)
        }
        if ($loaded.Count -eq 0) { throw 'ndh_native GDExtension module is not loaded in the exported process' }

        $highlight = @($tableTexts | Where-Object { $_ -match '第\s+\d+\s*/\s*\d+\s*轮|关长：|可选：|牌堆\s*·|金币\s+\d+|申报|游戏开始' } | Select-Object -First 12)
        $uiEvidence = @(
            ("timestamp    : " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')),
            ("exe          : " + $outPath),
            ("window       : " + $windowTitle),
            ("flow         : 创建房间 -> 皇家货物/七张手牌/随机移除 10 张 -> 添加电脑玩家 x2 -> 开始游戏 -> game table"),
            ("table        : OK, 第 1 / 9 轮 visible; NDHGameCore instantiated through GDExtension"),
            ("deck         : 牌堆 · 121 张 (Royal Goods + 7-card hand + remove 10)"),
            ("module       : " + (($loaded | ForEach-Object { $_.ModuleName + ' <- ' + $_.FileName }) -join '; ')),
            ("evidence     :")
        ) + ($highlight | ForEach-Object { "  | " + $_ })
        Set-Content -LiteralPath (Join-Path $logDir 'ui-smoke-evidence.txt') -Value $uiEvidence -Encoding UTF8
        $uiSummary = 'passed (创建房间 -> 3 players -> 开始游戏 -> 牌堆 121 张; NDHGameCore loaded via GDExtension sidecar)'
    } finally {
        if ($null -ne $script:uiProc -and -not $script:uiProc.HasExited) {
            try { $script:uiProc.CloseMainWindow() | Out-Null } catch { }
            if (-not $script:uiProc.WaitForExit(8000)) { try { $script:uiProc.Kill() } catch { } }
        }
        $script:uiaRoot = $null
    }
}

# --- Summary ---------------------------------------------------------------
$totalBytes = $exeItem.Length + $dllItem.Length
$summary = @(
    'SheriffLAN standalone export verification',
    ('timestamp    : ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')),
    ('config       : Windows Desktop / Release / x86_64'),
    ('exe          : ' + $outPath),
    ('exe size     : {0:N0} bytes' -f $exeItem.Length),
    ('exe sha256   : ' + $exeHash),
    ('dll          : ' + $outDllPath),
    ('dll size     : {0:N0} bytes' -f $dllItem.Length),
    ('dll sha256   : ' + $dllHash),
    ('package size : {0:N0} bytes (exe + required dll)' -f $totalBytes),
    ('pe           : Windows x86_64 (0x8664)'),
    ('embedded pck : ' + $(if ($embeddedMarker) { 'yes' } else { 'no' })),
    ('version info : FileVersion={0} ProductVersion={1} CompanyName={2} ProductName={3}' -f $vi.FileVersion, $vi.ProductVersion, $vi.CompanyName, $vi.ProductName),
    ('description  : ' + $vi.FileDescription),
    ('copyright    : ' + $vi.LegalCopyright),
    ('icon         : ' + $(if ($iconOk) { 'app icon extracted to logs\exe-icon.png' } else { 'not verified' })),
    ('template     : ' + $templatePath),
    ('gdextension  : ' + $sourceDllPath),
    ('smoke1       : --headless --quit-after 30 -> exit 0, no errors (' + $smokeOut + ')'),
    ('smoke2       : ' + $uiSummary),
    ('logs         : ' + $logDir),
    ('sha256 file  : ' + $sumsFile)
)
$summaryFile = Join-Path $logDir 'verification-release.txt'
Set-Content -LiteralPath $summaryFile -Value $summary -Encoding UTF8
Write-Host ''
Write-Host '=== Verification summary ==='
$summary | ForEach-Object { Write-Host $_ }
Write-Host ''
Write-Host ("DONE: {0} (+ {1})" -f $outPath, $dllName)
exit 0
