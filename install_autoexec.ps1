# Installs / removes the ACX autoexec loader in Volt.
# Auto Raid needs it: the raid runs on another server, so ACX Auto Farm must start there by itself.
# The loader only does anything inside Anime Champions X (GameId 10778033190) and just runs
# workspace\ACX\autofarm.lua (kept up to date by sync_to_volt.bat).
#   install : powershell -ExecutionPolicy Bypass -File install_autoexec.ps1
#   remove  : powershell -ExecutionPolicy Bypass -File install_autoexec.ps1 -Remove

param([switch]$Remove)
$ErrorActionPreference = "Stop"
$volt = Join-Path $env:LOCALAPPDATA "Volt"
if (-not (Test-Path $volt)) { throw "Volt folder not found: $volt" }
$autoexec = Join-Path $volt "autoexec"
$dest = Join-Path $autoexec "ACX_AutoFarm.luau"

if ($Remove) {
    if (Test-Path $dest) { Remove-Item $dest -Force; Write-Host "removed $dest" } else { Write-Host "not installed" }
    exit 0
}

New-Item -ItemType Directory -Force -Path $autoexec | Out-Null
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
$body = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "autoexec_loader.lua"))
[System.IO.File]::WriteAllText($dest, $body, $utf8NoBom)
Write-Host "installed $dest"
