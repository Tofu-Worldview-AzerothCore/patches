@echo off
title Tofu Worldview
rem Windows players: double-click this to open the Tofu Worldview launcher, which updates the game and starts it. It also makes a "Tofu Worldview" shortcut with the game's icon in this folder. Mac players use "Tofu Worldview (Mac).command" instead.
cd /d "%~dp0"
if not exist "%~dp0Tofu\tofu-patcher.ps1" (
  echo The Tofu folder is missing. Unzip the whole client again, or ask Chris.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Tofu\tofu-patcher.ps1" -Launch
if errorlevel 1 pause
