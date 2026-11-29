# Copies the ACX scripts into Volt:
#   Volt\workspace\ACX\autofarm.lua, recon.lua, dump.lua      <- the real scripts (read by the loader)
#   Volt\scripts\ACX Auto Farm / ACX Recon / ACX Dump .luau  <- loaders shown in Volt's script list
#   (autoexec auto-start is installed separately by install_autoexec.bat)
# Run again after editing any of the scripts.

$ErrorActionPreference = "Stop"
$src  = $PSScriptRoot
$volt = Join-Path $env:LOCALAPPDATA "Volt"
if (-not (Test-Path $volt)) { throw "Volt folder not found: $volt" }

$ws   = Join-Path $volt "workspace\ACX"
$list = Join-Path $volt "scripts"
New-Item -ItemType Directory -Force -Path $ws | Out-Null
New-Item -ItemType Directory -Force -Path $list | Out-Null

foreach ($f in @("autofarm.lua", "recon.lua", "dump.lua", "find.lua", "charinfo.lua", "roles.lua")) {
    Copy-Item -Path (Join-Path $src $f) -Destination (Join-Path $ws $f) -Force
    Write-Host "copied  workspace\ACX\$f"
}

$utf8NoBom = New-Object System.Text.UTF8Encoding $false
$template  = [System.IO.File]::ReadAllText((Join-Path $src "loader.lua"))
$loaders   = [ordered]@{ "ACX Auto Farm" = "ACX/autofarm.lua"; "ACX Recon" = "ACX/recon.lua"; "ACX Dump" = "ACX/dump.lua"; "ACX Find" = "ACX/find.lua"; "ACX Char Info" = "ACX/charinfo.lua"; "ACX Enemy Roles" = "ACX/roles.lua" }
foreach ($name in $loaders.Keys) {
    $body = $template -replace 'local FILE = "[^"]*"', ('local FILE = "' + $loaders[$name] + '"')
    $dest = Join-Path $list ($name + ".luau")
    [System.IO.File]::WriteAllText($dest, $body, $utf8NoBom)
    Write-Host "loader  scripts\$name.luau"
}
# one-click GitHub version (same as the loadstring in README.md)
$gh = [System.IO.File]::ReadAllText((Join-Path $src "loadstring.lua"))
[System.IO.File]::WriteAllText((Join-Path $list "ACX GitHub.luau"), $gh, $utf8NoBom)
Write-Host "loader  scripts\ACX GitHub.luau"
Write-Host "Done.  (autoexec is separate: install_autoexec.bat)"
