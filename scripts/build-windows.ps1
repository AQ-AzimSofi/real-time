# Builds RealtimeHUD.exe into build/windows. With -Install it is also copied to
# %LOCALAPPDATA%\Programs\RealtimeHUD and added to the Start menu.
param([switch]$Install)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$output = Join-Path $root 'build\windows'

dotnet publish (Join-Path $root 'windows\src\RealtimeHud') -c Release -r win-x64 --self-contained `
    -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=none -o $output
if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
Write-Host "Built $output\RealtimeHUD.exe"
if (-not $Install) { return }

if (Get-Process RealtimeHUD -ErrorAction SilentlyContinue) { throw 'Quit Realtime HUD from its tray icon first, then run this again' }
$target = Join-Path $env:LOCALAPPDATA 'Programs\RealtimeHUD'
New-Item -ItemType Directory -Force $target | Out-Null
Copy-Item (Join-Path $output 'RealtimeHUD.exe') $target -Force

$shortcutPath = Join-Path ([Environment]::GetFolderPath('Programs')) 'Realtime HUD.lnk'
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcutPath)
$shortcut.TargetPath = Join-Path $target 'RealtimeHUD.exe'
$shortcut.Save()
Write-Host "Installed. Open 'Realtime HUD' from the Start menu."
