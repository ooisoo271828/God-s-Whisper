@echo off
setlocal

set "TEST_SCRIPT=res://tests/test_runner.gd"

if not "%~1"=="" set "GODOT_EXE=%~1"
if not "%~2"=="" set "TEST_SCRIPT=%~2"

if not defined GODOT_EXE set "GODOT_EXE=E:\VibeCoding\Godot_v4.7.1-stable_win64.exe\Godot_v4.7.1-stable_win64_console.exe"

if not exist "%GODOT_EXE%" (
    echo Godot executable not found: %GODOT_EXE%
    exit /b 2
)
for %%I in ("%GODOT_EXE%") do set "GODOT_PATH_ATTRIBUTES=%%~aI"
if "%GODOT_PATH_ATTRIBUTES:~0,1%"=="d" (
    echo Godot executable path is a directory: %GODOT_EXE%
    exit /b 2
)

pushd "%~dp0.."
start "" /wait /b "%GODOT_EXE%" --headless --path . --script "%TEST_SCRIPT%" --log-file .godot/test.log
set "TEST_EXIT=%ERRORLEVEL%"
if exist ".godot\test.log" type ".godot\test.log"
popd

exit /b %TEST_EXIT%
