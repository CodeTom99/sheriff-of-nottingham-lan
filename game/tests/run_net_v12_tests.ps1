#requires -Version 5.1
<#
Headless tests for the v1.2 Net features (outside the main tools runner):

  store    test_net_session_store.gd      session files, host replay restore, failure paths
  abort    test_net_timeout_abort.gd      reconnect-grace timeout aborts to lobby and clears the save
  room     room_protocol_host.gd + 3x      password, ready gate, kick protocol
  restore  restore_host_crash/resume +     host crash -> restore -> client token reconnect
           restore_client.gd
  resume   resume_host + resume_client_a/b client cold-start resume (seat token from user://)

Usage:
  pwsh -NoProfile -File game/tests/run_net_v12_tests.ps1
  pwsh -NoProfile -File game/tests/run_net_v12_tests.ps1 -Only room
  pwsh -NoProfile -File game/tests/run_net_v12_tests.ps1 -GodotExe C:\Godot\Godot_v4.8-stable_win64.exe
#>
[CmdletBinding()]
param(
    [string]$GodotExe = "",
    [string]$Only = ""
)

$ErrorActionPreference = "Stop"
$testsDir = $PSScriptRoot
$gameDir = Split-Path -Parent $testsDir
$repoRoot = Split-Path -Parent $gameDir
if ([string]::IsNullOrWhiteSpace($GodotExe)) {
    $GodotExe = Join-Path $repoRoot "tools\godot\Godot_v4.8-stable_win64.exe"
}
if (-not (Test-Path -LiteralPath $GodotExe)) {
    Write-Host "Godot 4.8 executable not found: $GodotExe" -ForegroundColor Red
    exit 2
}
$GodotExe = (Resolve-Path -LiteralPath $GodotExe).Path
$logDir = Join-Path ([IO.Path]::GetTempPath()) ("ndh-net-v12-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$script:PassCount = 0
$script:FailCount = 0
$script:StartedAt = Get-Date

# The tests clean up after themselves; this is a safety net for aborted runs.
$configName = "诺丁汉警长 · 私人局域网版"
try {
    $nameMatch = Select-String -Path (Join-Path $gameDir "project.godot") -Pattern '^config/name="(.+)"\s*$' | Select-Object -First 1
    if ($nameMatch) { $configName = $nameMatch.Matches[0].Groups[1].Value }
} catch { }
$userDir = Join-Path $env:APPDATA ("Godot\app_userdata\" + $configName)

function Clear-SessionFiles {
    foreach ($file in @("host_session.json", "host_session.json.tmp", "client_session.json", "client_session.json.tmp",
                        "restore_e2e_fingerprint.json", "resume_e2e_fingerprint.json")) {
        $path = Join-Path $userDir $file
        if (Test-Path -LiteralPath $path) {
            try { Remove-Item -LiteralPath $path -Force } catch { }
        }
    }
}

function Read-TextFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return "" }
    try {
        return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8)
    } catch {
        return ""
    }
}

function Invoke-NetScenario {
    param(
        [string]$Label,
        [array]$Specs,
        [int]$TimeoutSec = 90
    )
    Clear-SessionFiles
    $entries = @()
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    foreach ($spec in $Specs) {
        if ($spec.ContainsKey("WaitFor")) {
            $waitFor = [string]$spec.WaitFor
            $waited = $false
            $waitDeadline = (Get-Date).AddSeconds(60)
            while ((Get-Date) -lt $waitDeadline) {
                $prior = @($entries | Where-Object { $_.Name -eq $waitFor })
                if ($prior.Count -gt 0 -and $prior[0].Process.HasExited) { $waited = $true; break }
                Start-Sleep -Milliseconds 100
            }
            if (-not $waited) { Write-Host ("  [WARN] {0}: WaitFor '{1}' was not observed before launching {2}" -f $Label, $waitFor, $spec.Name) -ForegroundColor Yellow }
        }
        if ($spec.ContainsKey("DelayMs") -and [int]$spec.DelayMs -gt 0) { Start-Sleep -Milliseconds ([int]$spec.DelayMs) }
        $argList = @("--headless", "--path", $gameDir, "--script", ("res://tests/" + $spec.Script))
        if ($spec.ContainsKey("Args") -and $spec.Args) { $argList += $spec.Args }
        $outPath = Join-Path $logDir ($Label + "-" + $spec.Name + ".out.log")
        $errPath = Join-Path $logDir ($Label + "-" + $spec.Name + ".err.log")
        $proc = Start-Process -FilePath $GodotExe -ArgumentList $argList -WorkingDirectory $repoRoot `
            -RedirectStandardOutput $outPath -RedirectStandardError $errPath -PassThru -WindowStyle Hidden
        # Windows PowerShell 5.1: cache the process handle before it exits,
        # otherwise ExitCode is reported as $null after HasExited becomes true.
        try { $null = $proc.Handle } catch { }
        $entries += [pscustomobject]@{
            Name = [string]$spec.Name
            Spec = $spec
            Process = $proc
            OutPath = $outPath
            ErrPath = $errPath
        }
    }
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $alive = @($entries | Where-Object { -not $_.Process.HasExited })
        if ($alive.Count -eq 0) { break }
        Start-Sleep -Milliseconds 150
    }
    Start-Sleep -Milliseconds 300
    $problems = @()
    foreach ($entry in $entries) {
        $proc = $entry.Process
        if (-not $proc.HasExited) {
            try { $proc.Kill() } catch { }
            try { $proc.WaitForExit(3000) | Out-Null } catch { }
            $problems += ("{0}: timeout after {1}s" -f $entry.Name, $TimeoutSec)
            continue
        }
        try { $proc.WaitForExit(1500) | Out-Null } catch { }
        $exitCode = $proc.ExitCode
        if ($exitCode -ne 0) { $problems += ("{0}: exit code {1}" -f $entry.Name, $exitCode) }
        $outText = Read-TextFile -Path $entry.OutPath
        $errText = Read-TextFile -Path $entry.ErrPath
        $marker = ""
        if ($entry.Spec.ContainsKey("Marker")) { $marker = [string]$entry.Spec.Marker }
        if ($marker -and ($outText -notmatch [regex]::Escape($marker))) {
            $problems += ("{0}: missing marker '{1}'" -f $entry.Name, $marker)
        }
        $combined = $outText + "`n" + $errText
        if ($combined -match "SCRIPT ERROR|Failed to load script|Parse Error:") {
            $problems += ("{0}: GDScript error in output" -f $entry.Name)
        }
        if ($combined -cmatch "\b[A-Z0-9_]+_FAILED\b") {
            $problems += ("{0}: failure marker in output" -f $entry.Name)
        }
    }
    $sw.Stop()
    if ($problems.Count -eq 0) {
        $script:PassCount++
        Write-Host ("[PASS] {0,-18} {1,5:N1}s" -f $Label, $sw.Elapsed.TotalSeconds) -ForegroundColor Green
    } else {
        $script:FailCount++
        Write-Host ("[FAIL] {0,-18} {1}" -f $Label, ($problems -join "; ")) -ForegroundColor Red
        foreach ($entry in $entries) {
            Write-Host ("    -- {0} stdout --" -f $entry.Name)
            Get-Content -LiteralPath $entry.OutPath -Encoding UTF8 -ErrorAction SilentlyContinue | Select-Object -Last 10 | ForEach-Object { Write-Host ("      " + $_) }
            Write-Host ("    -- {0} stderr --" -f $entry.Name)
            Get-Content -LiteralPath $entry.ErrPath -Encoding UTF8 -ErrorAction SilentlyContinue | Select-Object -Last 6 | ForEach-Object { Write-Host ("      " + $_) }
        }
    }
    Clear-SessionFiles
}

Write-Host "Godot: $GodotExe"
Write-Host "Logs:  $logDir"
Write-Host ""

if ($Only -eq "" -or $Only -eq "abort") {
    Invoke-NetScenario -Label "timeout_abort" -TimeoutSec 45 -Specs @(
        @{ Name = "abort"; Script = "test_net_timeout_abort.gd"; Marker = "NET_TIMEOUT_ABORT_OK" }
    )
}

if ($Only -eq "" -or $Only -eq "store") {
    Invoke-NetScenario -Label "session_store" -TimeoutSec 90 -Specs @(
        @{ Name = "store"; Script = "test_net_session_store.gd"; Marker = "NET_SESSION_STORE_OK" }
    )
}

if ($Only -eq "" -or $Only -eq "room") {
    Invoke-NetScenario -Label "room_protocol" -TimeoutSec 75 -Specs @(
        @{ Name = "host"; Script = "room_protocol_host.gd"; Marker = "ROOM_PROTOCOL_HOST_OK" },
        @{ Name = "wrong"; Script = "room_protocol_client.gd"; Args = @("--", "wrong"); Marker = "ROOM_PROTOCOL_CLIENT_WRONG_OK"; DelayMs = 250 },
        @{ Name = "ready"; Script = "room_protocol_client.gd"; Args = @("--", "ready"); Marker = "ROOM_PROTOCOL_CLIENT_READY_OK"; DelayMs = 300 },
        @{ Name = "kick"; Script = "room_protocol_client.gd"; Args = @("--", "kick"); Marker = "ROOM_PROTOCOL_CLIENT_KICK_OK"; DelayMs = 900 }
    )
}

if ($Only -eq "" -or $Only -eq "restore") {
    Invoke-NetScenario -Label "host_restore" -TimeoutSec 100 -Specs @(
        @{ Name = "crash"; Script = "restore_host_crash.gd"; Marker = "RESTORE_HOST1_SNAPSHOT" },
        @{ Name = "client"; Script = "restore_client.gd"; Marker = "RESTORE_CLIENT_OK"; DelayMs = 1200 },
        @{ Name = "resume"; Script = "restore_host_resume.gd"; Marker = "RESTORE_HOST2_OK"; WaitFor = "crash" }
    )
}

if ($Only -eq "" -or $Only -eq "resume") {
    Invoke-NetScenario -Label "client_resume" -TimeoutSec 105 -Specs @(
        @{ Name = "host"; Script = "resume_host.gd"; Marker = "RESUME_HOST_OK" },
        @{ Name = "client_a"; Script = "resume_client_a.gd"; Marker = "RESUME_CLIENT_A_OK"; DelayMs = 800 },
        @{ Name = "client_b"; Script = "resume_client_b.gd"; Marker = "RESUME_CLIENT_B_OK"; WaitFor = "client_a" }
    )
}

$elapsed = ((Get-Date) - $script:StartedAt).TotalSeconds
Write-Host ""
Write-Host "=================================================================="
if ($script:FailCount -eq 0 -and $script:PassCount -gt 0) {
    Write-Host ("NET V1.2 TESTS PASSED  ({0} passed, 0 failed, {1:N1}s)" -f $script:PassCount, $elapsed) -ForegroundColor Green
    Write-Host "Logs kept at: $logDir"
    exit 0
}
Write-Host ("NET V1.2 TESTS FAILED  ({0} passed, {1} failed, {2:N1}s)" -f $script:PassCount, $script:FailCount, $elapsed) -ForegroundColor Red
Write-Host "Logs kept at: $logDir"
exit 1
