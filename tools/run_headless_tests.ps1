#requires -Version 5.1
<#
Headless regression suite for the Sheriff of Nottingham LAN edition.

Runs:
  * native extension load + GDScript UI/rule unit tests
  * BotBrain self-play (base and Royal Goods + 7-card hand + random removal)
  * host-only solo game, lobby bots/options/pause and action timeout
  * multi-process LAN end-to-end (rules bot, real UI, reconnect, voice relay)

Usage:
  pwsh -NoProfile -File tools/run_headless_tests.ps1
  pwsh -NoProfile -File tools/run_headless_tests.ps1 -GodotExe C:\Godot\Godot_v4.8-stable_win64.exe
  pwsh -NoProfile -File tools/run_headless_tests.ps1 -SkipE2E
#>
[CmdletBinding()]
param(
    [string]$GodotExe = "",
    [switch]$SkipE2E,
    [switch]$SkipVoice
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$gameDir = Join-Path $repoRoot "game"

if ([string]::IsNullOrWhiteSpace($GodotExe)) {
    $GodotExe = Join-Path $PSScriptRoot "godot\Godot_v4.8-stable_win64.exe"
}
if (-not (Test-Path -LiteralPath $GodotExe)) {
    Write-Host "Godot 4.8 executable not found: $GodotExe" -ForegroundColor Red
    Write-Host "Download the Windows editor (about 70 MB) and pass -GodotExe, or place it at tools\godot\Godot_v4.8-stable_win64.exe."
    exit 2
}
$GodotExe = (Resolve-Path -LiteralPath $GodotExe).Path
$logDir = Join-Path ([IO.Path]::GetTempPath()) ("sheriff-lan-tests-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $logDir | Out-Null

$script:PassCount = 0
$script:FailCount = 0
$script:StartedAt = Get-Date

$configName = ""
try {
    $nameMatch = Select-String -Path (Join-Path $gameDir "project.godot") -Pattern '^config/name="(.+)"\s*$' | Select-Object -First 1
    if ($nameMatch) { $configName = $nameMatch.Matches[0].Groups[1].Value }
} catch { }
$userDir = ""
if (-not [string]::IsNullOrWhiteSpace($configName)) {
    $userDir = Join-Path $env:APPDATA ("Godot\app_userdata\" + $configName)
}

function Clear-SessionArtifacts {
    if ([string]::IsNullOrWhiteSpace($userDir)) { return }
    foreach ($file in @("host_session.json", "host_session.json.tmp", "client_session.json", "client_session.json.tmp")) {
        $path = Join-Path $userDir $file
        if (Test-Path -LiteralPath $path) {
            try { Remove-Item -LiteralPath $path -Force } catch { }
        }
    }
}

function Show-LogTail {
    param([string]$Path, [int]$Lines = 14)
    if (Test-Path -LiteralPath $Path) {
        Get-Content -LiteralPath $Path -ErrorAction SilentlyContinue | Select-Object -Last $Lines | ForEach-Object { Write-Host "      $_" }
    }
}

function Read-LogFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return "" }
    # Do not use [IO.File]::ReadAllText here: Start-Process may still be
    # releasing its redirected stdout handle for a just-exited child.
    for ($attempt = 0; $attempt -lt 25; $attempt++) {
        try {
            $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            $reader = New-Object IO.StreamReader($stream, [Text.Encoding]::UTF8)
            $text = $reader.ReadToEnd()
            $reader.Close()
            $stream.Close()
            return $text
        } catch {
            Start-Sleep -Milliseconds 120
        }
    }
    return ""
}

function Test-OutputProblems {
    param([string]$OutText, [string]$ErrText, [string]$RequiredMarker)
    $problems = @()
    if ($RequiredMarker -and ($OutText -notmatch [regex]::Escape($RequiredMarker))) {
        $problems += "missing marker '$RequiredMarker'"
    }
    $combined = $OutText + "`n" + $ErrText
    if ($combined -match "SCRIPT ERROR|Failed to load script|Parse Error:") {
        $problems += "GDScript error in output"
    }
    if ($OutText -cmatch "\b[A-Z0-9_]+_FAILED\b|BOT_SELFPLAY RESULT FAIL") {
        $problems += "failure marker in output"
    }
    return $problems
}

function Invoke-SingleTest {
    param(
        [string]$Label,
        [string]$Script,
        [string]$Arguments = "",
        [string]$RequiredMarker = "",
        [int]$TimeoutSec = 120
    )
    $outPath = Join-Path $logDir ($Label + ".out.log")
    $errPath = Join-Path $logDir ($Label + ".err.log")
    $argLine = '--headless --path "' + $gameDir + '" --script "res://tests/' + $Script + '.gd"'
    if ($Arguments) { $argLine += " " + $Arguments }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $GodotExe
    $psi.Arguments = $argLine
    $psi.WorkingDirectory = $repoRoot
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $process = [System.Diagnostics.Process]::Start($psi)
    $outTask = $process.StandardOutput.ReadToEndAsync()
    $errTask = $process.StandardError.ReadToEndAsync()
    $finished = $process.WaitForExit($TimeoutSec * 1000)
    if (-not $finished) {
        try { $process.Kill() } catch { }
        $process.WaitForExit(3000) | Out-Null
    }
    $outText = ""
    $errText = ""
    try { $outText = $outTask.Result } catch { }
    try { $errText = $errTask.Result } catch { }
    [IO.File]::WriteAllText($outPath, $outText, (New-Object Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText($errPath, $errText, (New-Object Text.UTF8Encoding($false)))
    $sw.Stop()
    $problems = @()
    if (-not $finished) { $problems += "timeout after $TimeoutSec s" }
    elseif ($process.ExitCode -ne 0) { $problems += "exit code $($process.ExitCode)" }
    $problems += Test-OutputProblems -OutText $outText -ErrText $errText -RequiredMarker $RequiredMarker
    if ($problems.Count -eq 0) {
        $script:PassCount++
        Write-Host ("[PASS] {0,-26} {1,5:N1}s" -f $Label, $sw.Elapsed.TotalSeconds) -ForegroundColor Green
    } else {
        $script:FailCount++
        Write-Host ("[FAIL] {0,-26} {1}" -f $Label, ($problems -join "; ")) -ForegroundColor Red
        Show-LogTail -Path $outPath -Lines 12
        Show-LogTail -Path $errPath -Lines 8
    }
}

function Invoke-MultiProcessTest {
    param(
        [string]$Label,
        [array]$Specs,
        [int]$TimeoutSec = 120
    )
    $entries = @()
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    foreach ($spec in $Specs) {
        if ($spec.ContainsKey("WaitFor")) {
            $waitFor = [string]$spec.WaitFor
            $waitDeadline = (Get-Date).AddSeconds(60)
            while ((Get-Date) -lt $waitDeadline) {
                $prior = @($entries | Where-Object { $_.Name -eq $waitFor })
                if ($prior.Count -gt 0 -and $prior[0].Process.HasExited) { break }
                Start-Sleep -Milliseconds 100
            }
        }
        if ($spec.DelayMs -gt 0) { Start-Sleep -Milliseconds $spec.DelayMs }
        $outPath = Join-Path $logDir ($Label + "-" + $spec.Name + ".out.log")
        $errPath = Join-Path $logDir ($Label + "-" + $spec.Name + ".err.log")
        $argList = @("--headless", "--path", $gameDir, "--script", ("res://tests/" + $spec.Script + ".gd"))
        if ($spec.ContainsKey("UserArgs") -and $spec.UserArgs) { $argList += $spec.UserArgs }
        $process = Start-Process -FilePath $GodotExe -ArgumentList $argList -WorkingDirectory $repoRoot `
            -RedirectStandardOutput $outPath -RedirectStandardError $errPath -PassThru -WindowStyle Hidden
        $entries += [pscustomobject]@{
            Name = [string]$spec.Name
            Spec = $spec
            Process = $process
            OutPath = $outPath
            ErrPath = $errPath
        }
    }
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $stillRunning = @($entries | Where-Object { -not $_.Process.HasExited })
        if ($stillRunning.Count -eq 0) { break }
        Start-Sleep -Milliseconds 200
    }
    $problemsAll = @()
    foreach ($entry in $entries) {
        $proc = $entry.Process
        if (-not $proc.HasExited) {
            try { $proc.Kill() } catch { }
            try { $proc.WaitForExit(3000) | Out-Null } catch { }
            $problemsAll += ("{0}: timeout" -f $entry.Spec.Name)
        }
    }
    # Let Start-Process finish flushing redirected logs before reading them.
    Start-Sleep -Milliseconds 300
    foreach ($entry in $entries) {
        $outText = Read-LogFile -Path $entry.OutPath
        $errText = Read-LogFile -Path $entry.ErrPath
        $marker = if ($entry.Spec.ContainsKey("Marker")) { $entry.Spec.Marker } else { "" }
        $problems = Test-OutputProblems -OutText $outText -ErrText $errText -RequiredMarker $marker
        foreach ($problem in $problems) { $problemsAll += ("{0}: {1}" -f $entry.Spec.Name, $problem) }
    }
    $sw.Stop()
    if ($problemsAll.Count -eq 0) {
        $script:PassCount++
        Write-Host ("[PASS] {0,-26} {1,5:N1}s" -f $Label, $sw.Elapsed.TotalSeconds) -ForegroundColor Green
    } else {
        $script:FailCount++
        Write-Host ("[FAIL] {0,-26} {1}" -f $Label, ($problemsAll -join "; ")) -ForegroundColor Red
        foreach ($entry in $entries) {
            Write-Host ("    -- {0} stdout --" -f $entry.Spec.Name)
            Show-LogTail -Path $entry.OutPath -Lines 8
            Write-Host ("    -- {0} stderr --" -f $entry.Spec.Name)
            Show-LogTail -Path $entry.ErrPath -Lines 6
        }
    }
}

function Invoke-ChildSuite {
    param(
        [string]$Label,
        [string]$ScriptPath,
        [string]$RequiredMarker,
        [int]$TimeoutSec = 240
    )
    $outPath = Join-Path $logDir ($Label + ".out.log")
    $errPath = Join-Path $logDir ($Label + ".err.log")
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "powershell.exe"
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $ScriptPath + '" -GodotExe "' + $GodotExe + '"'
    $psi.WorkingDirectory = $repoRoot
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $process = [System.Diagnostics.Process]::Start($psi)
    $outTask = $process.StandardOutput.ReadToEndAsync()
    $errTask = $process.StandardError.ReadToEndAsync()
    $finished = $process.WaitForExit($TimeoutSec * 1000)
    if (-not $finished) {
        try { $process.Kill() } catch { }
        $process.WaitForExit(3000) | Out-Null
    }
    $outText = ""
    $errText = ""
    try { $outText = $outTask.Result } catch { }
    try { $errText = $errTask.Result } catch { }
    [IO.File]::WriteAllText($outPath, $outText, (New-Object Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText($errPath, $errText, (New-Object Text.UTF8Encoding($false)))
    $sw.Stop()
    $problems = @()
    if (-not $finished) { $problems += "timeout after $TimeoutSec s" }
    elseif ($process.ExitCode -ne 0) { $problems += "exit code $($process.ExitCode)" }
    if ($RequiredMarker -and ($outText -notmatch [regex]::Escape($RequiredMarker))) {
        $problems += "missing marker '$RequiredMarker'"
    }
    if (($outText + "`n" + $errText) -match "SCRIPT ERROR|Failed to load script|Parse Error:") {
        $problems += "GDScript error in output"
    }
    if ($problems.Count -eq 0) {
        $script:PassCount++
        Write-Host ("[PASS] {0,-26} {1,5:N1}s" -f $Label, $sw.Elapsed.TotalSeconds) -ForegroundColor Green
    } else {
        $script:FailCount++
        Write-Host ("[FAIL] {0,-26} {1}" -f $Label, ($problems -join "; ")) -ForegroundColor Red
        Show-LogTail -Path $outPath -Lines 20
        Show-LogTail -Path $errPath -Lines 8
    }
}

Write-Host "Godot: $GodotExe"
Write-Host "Logs:  $logDir"
Write-Host "Repo:  $repoRoot"
Write-Host ""
Clear-SessionArtifacts

# ---------------------------------------------------------------------------
# 1. Single-process headless tests.
# ---------------------------------------------------------------------------
Invoke-SingleTest -Label "extension" -Script "test_extension" -RequiredMarker "start_game:" -TimeoutSec 60
Invoke-SingleTest -Label "load_screens" -Script "test_load_screens" -RequiredMarker "LOADED res://scenes/game_table.tscn" -TimeoutSec 60
Invoke-SingleTest -Label "main_menu_v12" -Script "test_main_menu_v12" -RequiredMarker "MAIN_MENU_V12_OK" -TimeoutSec 60
Invoke-SingleTest -Label "resume_ui_v12" -Script "test_resume_ui_v12" -RequiredMarker "RESUME_UI_OK" -TimeoutSec 60
Invoke-SingleTest -Label "ui_kit" -Script "test_ui_kit" -TimeoutSec 60
Invoke-SingleTest -Label "rules_reference" -Script "test_rules_reference" -RequiredMarker "RULES_REF_OK" -TimeoutSec 60
Invoke-SingleTest -Label "sfx" -Script "test_sfx" -RequiredMarker "SFX_TEST_OK" -TimeoutSec 60
Invoke-SingleTest -Label "profile_store" -Script "test_profile_store" -RequiredMarker "PROFILE_TEST_OK" -TimeoutSec 90
Invoke-SingleTest -Label "tutorial_overlay" -Script "test_tutorial_overlay" -RequiredMarker "TUTORIAL_TEST_OK" -TimeoutSec 60
Invoke-SingleTest -Label "voice_settings" -Script "test_voice_settings" -RequiredMarker "VOICE_SETTINGS_OK" -TimeoutSec 90
Invoke-SingleTest -Label "table_states" -Script "test_table_states" -RequiredMarker "DONE" -TimeoutSec 90
Invoke-SingleTest -Label "table_interactions" -Script "test_table_interactions" -RequiredMarker "DONE" -TimeoutSec 90
Invoke-SingleTest -Label "table_sheriff" -Script "test_table_sheriff" -TimeoutSec 90
Invoke-SingleTest -Label "payment_modal" -Script "test_payment_modal" -RequiredMarker "DONE" -TimeoutSec 60
Invoke-SingleTest -Label "table_royal" -Script "test_table_royal" -RequiredMarker "TABLE_ROYAL_OK" -TimeoutSec 90
Invoke-SingleTest -Label "bot_brain" -Script "test_bot_brain" -RequiredMarker "BOT_BRAIN_TEST RESULT PASS" -TimeoutSec 180
Invoke-SingleTest -Label "bot_selfplay_base" -Script "bot_selfplay" -Arguments "-- --players 3,4,5 --difficulty 0,1,2,3,4,5 --games 1 --seed-base 2026" -RequiredMarker "BOT_SELFPLAY RESULT PASS" -TimeoutSec 120
Invoke-SingleTest -Label "bot_selfplay_royal" -Script "bot_selfplay" -Arguments "-- --players 3,4,5 --difficulty 0,1,2,3,4,5 --games 1 --seed-base 3026 --royal --hand-size 7 --remove-random 10" -RequiredMarker "BOT_SELFPLAY RESULT PASS" -TimeoutSec 120
Invoke-SingleTest -Label "solo_game" -Script "test_solo_game" -RequiredMarker "SOLO_GAME_OK" -TimeoutSec 120
Invoke-SingleTest -Label "lobby_bots_pause" -Script "test_lobby_bots" -RequiredMarker "LOBBY_BOTS_OK" -TimeoutSec 90
Invoke-SingleTest -Label "timeout_auto" -Script "test_timeout_auto" -RequiredMarker "TIMEOUT_AUTO_OK" -TimeoutSec 60

if (-not $SkipE2E) {
    Write-Host ""
    Write-Host "--- multi-process LAN end-to-end ---"
    Invoke-MultiProcessTest -Label "net_bot_e2e" -TimeoutSec 110 -Specs @(
        @{ Name = "host"; Script = "net_host_bot"; Marker = "HOST_GAME_OVER rounds=" },
        @{ Name = "alice"; Script = "net_client_bot"; UserArgs = @("--", "Alice"); Marker = "CLIENT_GAME_OVER name=Alice"; DelayMs = 1500 },
        @{ Name = "bob"; Script = "net_client_bot"; UserArgs = @("--", "Bob"); Marker = "CLIENT_GAME_OVER name=Bob"; DelayMs = 450 }
    )
    Invoke-MultiProcessTest -Label "ui_e2e" -TimeoutSec 120 -Specs @(
        @{ Name = "host"; Script = "ui_e2e_host"; Marker = "HOST_UI_GAME_OVER rounds=" },
        @{ Name = "alice"; Script = "ui_e2e_client"; UserArgs = @("--", "Alice"); Marker = "CLIENT_UI_GAME_OVER name=Alice"; DelayMs = 1800 },
        @{ Name = "bob"; Script = "ui_e2e_client"; UserArgs = @("--", "Bob"); Marker = "CLIENT_UI_GAME_OVER name=Bob"; DelayMs = 450 }
    )
    Invoke-MultiProcessTest -Label "reconnect_e2e" -TimeoutSec 60 -Specs @(
        @{ Name = "host"; Script = "reconnect_host"; Marker = "RECONNECT_HOST_OK" },
        @{ Name = "client"; Script = "reconnect_client"; Marker = "RECONNECT_CLIENT_OK"; DelayMs = 1200 }
    )
    Invoke-ChildSuite -Label "net_v12_room_resume" -ScriptPath (Join-Path $repoRoot "game\tests\run_net_v12_tests.ps1") `
        -RequiredMarker "NET V1.2 TESTS PASSED" -TimeoutSec 300
    Invoke-MultiProcessTest -Label "resume_ui_e2e" -TimeoutSec 80 -Specs @(
        @{ Name = "host"; Script = "resume_host"; Marker = "RESUME_HOST_OK" },
        @{ Name = "a"; Script = "resume_client_a"; Marker = "RESUME_CLIENT_A_OK"; DelayMs = 800 },
        @{ Name = "b"; Script = "resume_ui_client"; Marker = "RESUME_UI_CLIENT_OK"; WaitFor = "a" }
    )
    if (-not $SkipVoice) {
        Invoke-MultiProcessTest -Label "voice_relay_e2e" -TimeoutSec 60 -Specs @(
            @{ Name = "host"; Script = "voice_net_host"; Marker = "VOICE_HOST_OK=true" },
            @{ Name = "a"; Script = "voice_net_client"; UserArgs = @("--", "A"); Marker = "VOICE_CLIENT_A_OK=true"; DelayMs = 1200 },
            @{ Name = "b"; Script = "voice_net_client"; UserArgs = @("--", "B"); Marker = "VOICE_CLIENT_B_OK=true"; DelayMs = 350 }
        )
    }
}

$elapsed = ((Get-Date) - $script:StartedAt).TotalSeconds
Clear-SessionArtifacts
Write-Host ""
Write-Host "=================================================================="
if ($script:FailCount -eq 0) {
    Write-Host ("ALL HEADLESS TESTS PASSED  ({0} passed, 0 failed, {1:N1}s)" -f $script:PassCount, $elapsed) -ForegroundColor Green
    Write-Host "Logs kept at: $logDir"
    exit 0
}
Write-Host ("HEADLESS TESTS FAILED  ({0} passed, {1} failed, {2:N1}s)" -f $script:PassCount, $script:FailCount, $elapsed) -ForegroundColor Red
Write-Host "Logs kept at: $logDir"
exit 1
