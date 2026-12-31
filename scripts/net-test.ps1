# Online test on one PC: launches game windows that connect through the game's own developer
# lobby (ENet on 127.0.0.1:25565, no Steam networking). Deploy first (scripts/deploy.ps1).
#   scripts/net-test.ps1 [-Scenario basic,reconnect]
#        automated; runs every scenario by default (about 18 min). Scenarios are described in
#        mod/malort/debug/net_test.gd: basic, mismatch, drop-play, drop-give, reconnect, firewater,
#        roulette, bootlegging, mash.
#   scripts/net-test.ps1 -Manual [-Players 3]
#        hands-on: tiled windows that auto host/join the lobby; press START in the host window
#        (top right). F1 = debug menu.
param(
    [string[]]$Scenario = @("basic", "mismatch", "drop-play", "drop-give", "reconnect", "firewater", "roulette", "bootlegging", "mash"),
    [switch]$Manual,
    [ValidateRange(2, 4)][int]$Players = 2,
    [int]$TimeoutSec = 420,
    [string]$GameDir = "C:\Program Files (x86)\Steam\steamapps\common\party project\Machine Party_Windows"
)
$ErrorActionPreference = "Stop"
$exe = Join-Path $GameDir "Machine Party.exe"
$userDir = Join-Path $env:APPDATA "Godot\app_userdata\Machine Party"
$logDir = Join-Path $userDir "logs"
New-Item -ItemType Directory -Force $logDir | Out-Null
if (Get-Process "Machine Party" -ErrorAction SilentlyContinue) { throw "Close running Machine Party windows first." }

# The game's debug lobby reads plain engine args: "1".."4" tile the window into a screen quarter,
# "host"/"join" press those buttons. Our flags go after "--". Each window gets its own log.
function Start-Peer([int]$slot, [string]$tag, [string[]]$gameArgs, [string[]]$userArgs) {
    $log = Join-Path $logDir "net_$tag.log"
    Remove-Item $log -ErrorAction SilentlyContinue
    $argv = @("--log-file", "`"$log`"", "$slot") + $gameArgs + @("--") + $userArgs
    Start-Process -FilePath $exe -ArgumentList $argv -PassThru
}

function Wait-Exit($procs, [datetime]$deadline) {
    while ((Get-Date) -lt $deadline -and ($procs | Where-Object { -not $_.HasExited })) { Start-Sleep -Seconds 2 }
}

if ($Manual) {
    Start-Peer 1 "host" @("host", "-debug-tools") @("--malort-net-lobby") | Out-Null
    for ($i = 2; $i -le $Players; $i++) {
        Start-Sleep -Seconds 3
        Start-Peer $i "guest$i" @("join", "-debug-tools") @("--malort-net-lobby") | Out-Null
    }
    Write-Host "Launched $Players windows. Press START in the host window once everyone is in the lobby."
    Write-Host "Logs: $logDir\net_*.log"
    return
}

function Invoke-Scenario([string]$name) {
    $tags = @("host", "join") + $(if ($name -eq "reconnect") { @("join2") } else { @() })
    foreach ($t in $tags) { Remove-Item (Join-Path $userDir "malort_net_test_$t.json") -ErrorAction SilentlyContinue }
    $flag = "--malort-net-scenario=$name"
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $hostProc = Start-Peer 1 "host" @() @("--malort-net-test=host", $flag)
    Start-Sleep -Seconds 3
    $joinProc = Start-Peer 2 "join" @() @("--malort-net-test=join", $flag)
    $procs = @($hostProc, $joinProc)
    if ($name -eq "reconnect") {
        Wait-Exit @($joinProc) $deadline  # the first guest leaves on purpose...
        Start-Sleep -Seconds 3
        $procs += Start-Peer 2 "join2" @() @("--malort-net-test=join", $flag, "--malort-net-phase=2")  # ...and comes back
    }
    Wait-Exit $procs $deadline
    Get-Process "Machine Party" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2

    $ok = $true
    $reports = @{}
    foreach ($t in $tags) {
        $path = Join-Path $userDir "malort_net_test_$t.json"
        if (-not (Test-Path $path)) { Write-Host "  [$t] no report (see $logDir\net_$t.log)"; $ok = $false; continue }
        $rep = Get-Content $path -Raw | ConvertFrom-Json
        $reports[$t] = $rep
        $errors = @(Select-String -Path (Join-Path $logDir "net_$t.log") -Pattern "SCRIPT ERROR" -ErrorAction SilentlyContinue)
        Write-Host "  [$t] outcome=$($rep.outcome) passed=$($rep.passed) script_errors=$($errors.Count)"
        $rep.checks.PSObject.Properties | ForEach-Object { Write-Host ("      {0,-30} {1}" -f $_.Name, $_.Value) }
        if (-not $rep.passed) { $ok = $false }
        if ($errors.Count -gt 0) { $errors | Select-Object -First 5 | ForEach-Object { Write-Host "      $($_.Line)" }; $ok = $false }
    }
    if ($name -eq "basic" -and $reports.Count -eq 2) {
        # Every peer must have seen the same result on every station, and the same picker grid.
        foreach ($field in "results", "picks") {
            $a = $reports.host.$field | ConvertTo-Json -Compress -Depth 5
            $b = $reports.join.$field | ConvertTo-Json -Compress -Depth 5
            $same = $a -eq $b -and $a -ne "null"
            Write-Host "      $field identical on both peers: $same"
            if (-not $same) { $ok = $false }
        }
    }
    return $ok
}

$summary = [ordered]@{}
foreach ($name in $Scenario) {
    Write-Host "=== $name"
    $summary[$name] = Invoke-Scenario $name
}
Write-Host "=== summary"
$summary.GetEnumerator() | ForEach-Object { Write-Host ("  {0,-10} {1}" -f $_.Key, $(if ($_.Value) { "PASS" } else { "FAIL" })) }
$allOk = -not ($summary.Values -contains $false)
Write-Host ($(if ($allOk) { "NET TEST: PASS" } else { "NET TEST: FAIL" }))
if (-not $allOk) { exit 1 }
