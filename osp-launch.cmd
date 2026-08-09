@echo off
chcp 65001 >nul
title OSPanel Launcher

rem Вся логика (меню, чтение osp-launch.ini, запуск команд) — в osp-launch.ps1.
rem Здесь только запуск с нужной кодировкой и заголовком окна.

powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0osp-launch.ps1" %*

exit /b
