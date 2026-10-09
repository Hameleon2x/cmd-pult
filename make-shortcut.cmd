@echo off
rem ---------------------------------------------------------------------------
rem  Creates Pult.lnk on the Desktop that starts pult.cmd from this folder.
rem  Run it again after moving the folder - the shortcut stores an absolute path.
rem
rem  The shortcut targets cmd.exe, not pult.cmd itself: Windows does not let
rem  you pin .cmd/.bat files to the taskbar, but a cmd.exe shortcut pins fine.
rem
rem  Keep this file ASCII-only (same reason as pult.cmd).
rem ---------------------------------------------------------------------------
set "PULT_DIR=%~dp0"

powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "$d = $env:PULT_DIR.TrimEnd('\'); $q = [char]34; $cmd = Join-Path $env:SystemRoot 'System32\cmd.exe'; $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Pult.lnk'; $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk); $s.TargetPath = $cmd; $s.Arguments = '/c ' + $q + $q + $d + '\pult.cmd' + $q + $q; $s.WorkingDirectory = $d; $s.IconLocation = $cmd + ',0'; $s.Save(); Write-Host ('Created: ' + $lnk)"
if errorlevel 1 (
    echo Failed to create the shortcut.
) else (
    echo To pin it: right-click the shortcut - "Pin to taskbar".
)
echo.
pause
