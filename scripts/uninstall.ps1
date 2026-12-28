# Removes the mod from the game folder, restoring the vanilla game.
param(
    [string]$GameDir = "C:\Program Files (x86)\Steam\steamapps\common\party project\Machine Party_Windows"
)
foreach ($p in @("override.cfg", "malort")) {
    $full = Join-Path $GameDir $p
    if (Test-Path $full) { Remove-Item $full -Recurse -Force; Write-Host "Removed $full" }
}
