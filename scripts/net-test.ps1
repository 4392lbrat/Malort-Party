# Online test on one PC: launches game windows that connect through the game's own developer
# lobby (ENet on 127.0.0.1:25565, no Steam networking). Deploy first (scripts/deploy.ps1).
#   scripts/net-test.ps1                 automated: host + guest play Steady Pour and Slide the Glass,
#                                        then both reports are checked and compared (about 3 min)
#   scripts/net-test.ps1 -Manual [-Players 3]
#                                        hands-on: tiled windows that auto host/join the lobby;
#                                        press START in the host window (top right). F1 = debug menu.
param(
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
# "host"/"join" press those buttons. Our flags go after "--".
function Start-Peer([int]$slot, [string]$tag, [string[]]$gameArgs, [string[]]$userArgs) {
    $log = Join-Path $logDir "net_$tag.log"
    Remove-Item $log -ErrorAction SilentlyContinue
    $argv = @("--log-file", "`"$log`"", "$slot") + $gameArgs + @("--") + $userArgs
    Start-Process -FilePath $exe -ArgumentList $argv -PassThru
}

if ($Manual) {
    $procs = @(Start-Peer 1 "host" @("host", "-debug-tools") @("--malort-net-lobby"))
    for ($i = 2; $i -le $Players; $i++) {
        Start-Sleep -Seconds 3
        $procs += Start-Peer $i "guest$i" @("join", "-debug-tools") @("--malort-net-lobby")
    }
    Write-Host "Launched $Players windows. Press START in the host window once everyone is in the lobby."
    Write-Host "Logs: $logDir\net_*.log"
    return
}

foreach ($r in "host", "join") { Remove-Item (Join-Path $userDir "malort_net_test_$r.json") -ErrorAction SilentlyContinue }
$hostProc = Start-Peer 1 "host" @() @("--malort-net-test=host")
Start-Sleep -Seconds 3
$joinProc = Start-Peer 2 "join" @() @("--malort-net-test=join")
Write-Host "Host and guest launched; waiting up to $TimeoutSec s..."
$deadline = (Get-Date).AddSeconds($TimeoutSec)
while ((Get-Date) -lt $deadline -and -not ($hostProc.HasExited -and $joinProc.HasExited)) { Start-Sleep -Seconds 2 }
Get-Process "Machine Party" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

$ok = $true
$reports = @{}
foreach ($r in "host", "join") {
    $path = Join-Path $userDir "malort_net_test_$r.json"
    if (-not (Test-Path $path)) { Write-Host "[$r] no report (see $logDir\net_$r.log)"; $ok = $false; continue }
    $rep = Get-Content $path -Raw | ConvertFrom-Json
    $reports[$r] = $rep
    Write-Host "[$r] outcome=$($rep.outcome) passed=$($rep.passed)"
    $rep.checks.PSObject.Properties | ForEach-Object { Write-Host ("    {0,-32} {1}" -f $_.Name, $_.Value) }
    if (-not $rep.passed) { $ok = $false }
    $errors = @(Select-String -Path (Join-Path $logDir "net_$r.log") -Pattern "SCRIPT ERROR" -ErrorAction SilentlyContinue)
    Write-Host "    script errors in log: $($errors.Count)"
    if ($errors.Count -gt 0) { $errors | Select-Object -First 5 | ForEach-Object { Write-Host "      $($_.Line)" }; $ok = $false }
}
if ($reports.Count -eq 2) {
    # Every peer must have seen the same result on every station.
    $a = ($reports.host.results | ForEach-Object { "$($_.game)|$($_.id)|$($_.text)" }) -join "`n"
    $b = ($reports.join.results | ForEach-Object { "$($_.game)|$($_.id)|$($_.text)" }) -join "`n"
    $same = $a -eq $b -and $a -ne ""
    Write-Host "results identical on both peers: $same"
    if (-not $same) { Write-Host "  host:`n$a`n  guest:`n$b"; $ok = $false }
}
Write-Host ($(if ($ok) { "NET TEST: PASS" } else { "NET TEST: FAIL" }))
if (-not $ok) { exit 1 }
