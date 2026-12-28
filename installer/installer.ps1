# Malort Party installer for players: finds Machine Party in Steam, then installs or removes the mod.
# Run by "Install Malort Party.bat" / "Uninstall Malort Party.bat" next to the files\ folder that
# holds this script, malort\ (the pack and overrides) and version.txt. Built by scripts/package.ps1.
#   installer.ps1 [-Uninstall] [-GameDir <path>] [-Quiet]
# -Quiet prints instead of showing dialogs (for testing). Keep this file ASCII: PowerShell 5.1 reads
# BOM-less scripts in the system codepage.
param(
    [switch]$Uninstall,
    [string]$GameDir = "",
    [switch]$Quiet
)
$ErrorActionPreference = "Stop"
$Title = "Malort Party"
$Exe = "Machine Party.exe"
$Marker = "Malort-Party"  # in every override.cfg we write
Add-Type -AssemblyName System.Windows.Forms

function Say([string]$Text, [string]$Icon = "Information") {
    if ($Quiet) { Write-Host "[$Icon] $Text"; return }
    [System.Windows.Forms.MessageBox]::Show($Text, $Title, "OK", $Icon) | Out-Null
}

function Test-GameDir([string]$Dir) {
    return $Dir -and (Test-Path -LiteralPath (Join-Path $Dir $Exe))
}

# Every Steam library on this PC (Steam's own folder plus any others listed in libraryfolders.vdf).
function Get-SteamLibraries {
    $roots = @()
    foreach ($key in @("HKCU:\Software\Valve\Steam", "HKLM:\SOFTWARE\WOW6432Node\Valve\Steam", "HKLM:\SOFTWARE\Valve\Steam")) {
        try {
            $item = Get-ItemProperty -Path $key -ErrorAction Stop
            foreach ($name in @("SteamPath", "InstallPath")) {
                if ($item.$name) { $roots += ($item.$name -replace "/", "\") }
            }
        } catch { }
    }
    $roots += "${env:ProgramFiles(x86)}\Steam"
    $libraries = @()
    foreach ($root in ($roots | Select-Object -Unique)) {
        $libraries += $root
        $vdf = Join-Path $root "steamapps\libraryfolders.vdf"
        if (Test-Path -LiteralPath $vdf) {
            foreach ($m in (Select-String -LiteralPath $vdf -Pattern '"path"\s+"([^"]+)"')) {
                $libraries += ($m.Matches[0].Groups[1].Value -replace "\\\\", "\")
            }
        }
    }
    return $libraries | Select-Object -Unique
}

function Find-Game {
    foreach ($lib in Get-SteamLibraries) {
        $common = Join-Path $lib "steamapps\common"
        $guess = Join-Path $common "party project\Machine Party_Windows"
        if (Test-GameDir $guess) { return $guess }
        if (Test-Path -LiteralPath $common) {
            # In case the folder names ever change: any folder two levels down with the exe.
            $found = Get-ChildItem -LiteralPath $common -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                @($_.FullName) + @(Get-ChildItem -LiteralPath $_.FullName -Directory -ErrorAction SilentlyContinue | ForEach-Object FullName)
            } | Where-Object { Test-GameDir $_ } | Select-Object -First 1
            if ($found) { return $found }
        }
    }
    return $null
}

function Ask-GameDir {
    if ($Quiet) { return $null }
    Say "I couldn't find Machine Party automatically.`n`nIn the next window, pick the Machine Party folder (the one with '$Exe' in it).`n`nTip: in Steam, right-click Machine Party > Manage > Browse local files to see where it is."
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = "Pick the Machine Party folder (it has $Exe in it)"
    if ($dialog.ShowDialog() -ne "OK") { return $null }
    $dir = $dialog.SelectedPath
    if (Test-GameDir $dir) { return $dir }
    $inner = Join-Path $dir "Machine Party_Windows"  # they picked the folder above it
    if (Test-GameDir $inner) { return $inner }
    Say "That folder doesn't have '$Exe' in it, so nothing was changed. Run the installer again and pick the right folder." "Warning"
    return $null
}

function Test-Writable([string]$Dir) {
    $probe = Join-Path $Dir ".malort_write_test"
    try { [System.IO.File]::WriteAllText($probe, "ok"); Remove-Item -LiteralPath $probe -Force; return $true } catch { return $false }
}

$here = Split-Path -Parent $PSCommandPath
$version = if (Test-Path -LiteralPath "$here\version.txt") { (Get-Content -LiteralPath "$here\version.txt" -TotalCount 1).Trim() } else { "?" }
if (-not $Uninstall -and -not (Test-Path -LiteralPath "$here\malort\malort.pck")) {
    Say "Some installer files are missing.`n`nRight-click the zip you downloaded, choose 'Extract All...', then open the extracted folder and double-click 'Install Malort Party' again." "Error"
    exit 1
}

if (-not (Test-GameDir $GameDir)) { $GameDir = Find-Game }
if (-not $GameDir) { $GameDir = Ask-GameDir }
if (-not $GameDir) {
    if ($Quiet) { Say "Machine Party not found." "Error" }
    exit 1
}

if (Get-Process -Name "Machine Party" -ErrorAction SilentlyContinue) {
    Say "Machine Party is running. Close the game, then run this again." "Warning"
    exit 1
}

# Steam's folder is normally writable without admin; if not, ask Windows for permission and rerun.
if (-not (Test-Writable $GameDir)) {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($isAdmin -or $Quiet) {
        Say "Windows won't let me write to the game folder:`n$GameDir" "Error"
        exit 1
    }
    $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"", "-GameDir", "`"$GameDir`"")
    if ($Uninstall) { $argList += "-Uninstall" }
    Start-Process powershell -Verb RunAs -ArgumentList $argList
    exit 0
}

$modDir = Join-Path $GameDir "malort"
$cfg = Join-Path $GameDir "override.cfg"
$backup = Join-Path $GameDir "override.cfg.before-malort"
$ours = (Test-Path -LiteralPath $cfg) -and ((Get-Content -LiteralPath $cfg -Raw) -match $Marker)
# Only ever delete a malort folder we put there (it has our pack in it).
$modIsOurs = Test-Path -LiteralPath (Join-Path $modDir "malort.pck")
if ((Test-Path -LiteralPath $modDir) -and -not $modIsOurs) {
    Say "The game folder already has a 'malort' folder that isn't from this mod, so nothing was changed:`n$modDir" "Warning"
    exit 1
}

try {
    if ($Uninstall) {
        if (Test-Path -LiteralPath $modDir) { Remove-Item -LiteralPath $modDir -Recurse -Force }
        if ($ours) { Remove-Item -LiteralPath $cfg -Force }
        if ((Test-Path -LiteralPath $backup) -and -not (Test-Path -LiteralPath $cfg)) { Move-Item -LiteralPath $backup $cfg }
        Say "Malort Party is removed. Machine Party is back to normal."
        exit 0
    }

    # Keep someone else's override.cfg (another mod) instead of overwriting it.
    if ((Test-Path -LiteralPath $cfg) -and -not $ours) { Copy-Item -LiteralPath $cfg $backup -Force }
    if (Test-Path -LiteralPath $modDir) { Remove-Item -LiteralPath $modDir -Recurse -Force }
    Copy-Item -LiteralPath "$here\malort" $modDir -Recurse -Force
    $globals = (Join-Path $modDir "overrides\autoloads\globals.gd") -replace "\\", "/"
    $text = "; Written by the Malort Party $version installer ($Marker). Run 'Uninstall Malort Party' to remove.`n" +
        "[autoload]`n`nGlobals=`"*$globals`"`nMalort=`"*res://malort/malort.gd`"`n"
    # No BOM: Godot silently ignores an override.cfg that starts with one.
    [System.IO.File]::WriteAllText($cfg, $text, (New-Object System.Text.UTF8Encoding $false))
} catch {
    Say "Something went wrong, so the mod may not be fully installed:`n`n$($_.Exception.Message)`n`nClose the game and Steam's file check, then try again." "Error"
    exit 1
}

Say ("Malort Party $version is installed!`n`n" +
    "Start Machine Party from Steam as usual. The main menu should say 'MALORT PARTY v$version' at the top.`n`n" +
    "Playing online: everyone in the lobby needs Malort Party $version installed.`n`n" +
    "To go back to the normal game, double-click 'Uninstall Malort Party'.")
exit 0
