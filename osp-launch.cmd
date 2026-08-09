@echo off
rem ---------------------------------------------------------------------------
rem  Entry point for the launcher. All logic (menu, osp-launch.ini, running
rem  commands) lives in osp-launch.ps1 -- this file only sets the console code
rem  page and the window title.
rem
rem  Keep this file ASCII-only! After "chcp 65001" cmd re-reads the remaining
rem  lines using the new code page, so any non-ASCII text below would be
rem  mangled and executed as garbage commands.
rem ---------------------------------------------------------------------------
chcp 65001 >nul
title OSPanel Launcher

powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0osp-launch.ps1" %*

exit /b
