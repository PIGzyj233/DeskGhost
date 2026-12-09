@echo off
setlocal
set "GODOT=%GODOT_EXE%"
if "%GODOT%"=="" if exist "%~dp0..\tools\godot-4.7.2\Godot_v4.7.2-stable_win64.exe" (
    set "GODOT=%~dp0..\tools\godot-4.7.2\Godot_v4.7.2-stable_win64.exe"
)
if "%GODOT%"=="" (
    where godot >nul 2>nul && set "GODOT=godot"
)
if "%GODOT%"=="" (
    echo [ERROR] Godot 4.7.2 executable not found.
    echo Set GODOT_EXE or place Godot_v4.7.2-stable_win64.exe under ..\tools\godot-4.7.2\
    pause
    exit /b 1
)
start "" "%GODOT%" --path "%~dp0."
