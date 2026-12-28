# Builds the download for players: build\MalortParty-<version>.zip, with a double-click installer
# (installer\: the .bat launchers, installer.ps1, READ ME.txt). Send the zip; the READ ME says the rest.
#   scripts/package.ps1 [-NoBuild]
param([switch]$NoBuild)
$ErrorActionPreference = "Stop"
$repo = (Resolve-Path "$PSScriptRoot\..").Path

if (-not $NoBuild) { & "$PSScriptRoot\deploy.ps1" -BuildOnly }
$pck = Join-Path $repo "build\malort.pck"
if (-not (Test-Path $pck)) { throw "No build\malort.pck: run without -NoBuild" }

$version = (Select-String -Path "$repo\mod\malort\malort.gd" -Pattern 'MOD_VERSION: String = "([^"]+)"').Matches[0].Groups[1].Value
$name = "MalortParty-$version"
$stage = Join-Path $repo "build\$name"
$zip = Join-Path $repo "build\$name.zip"
Remove-Item $stage, $zip -Recurse -Force -ErrorAction SilentlyContinue

# Layout: the two launchers and the READ ME on top, everything else in files\ (what installer.ps1 expects).
New-Item -ItemType Directory -Force "$stage\files\malort" | Out-Null
Copy-Item "$repo\installer\*.bat" $stage
(Get-Content "$repo\installer\READ ME.txt" -Raw).Replace("{VERSION}", $version) | Set-Content "$stage\READ ME.txt" -Encoding ascii -NoNewline
Copy-Item "$repo\installer\installer.ps1" "$stage\files"
Set-Content "$stage\files\version.txt" $version -Encoding ascii
Copy-Item $pck "$stage\files\malort"
Copy-Item "$repo\overrides" "$stage\files\malort" -Recurse

Compress-Archive -Path $stage -DestinationPath $zip
Write-Host "Built $zip"
