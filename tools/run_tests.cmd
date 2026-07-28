@echo off
setlocal

set "GODOT_EXE=D:\Godot\Godot_v4.7.1-stable_win64.exe"
set "TEST_SCRIPT=res://tests/test_runner.gd"

if not "%~1"=="" set "GODOT_EXE=%~1"
if not "%~2"=="" set "TEST_SCRIPT=%~2"

if not exist "%GODOT_EXE%" (
    echo Godot executable not found: %GODOT_EXE%
    exit /b 2
)

pushd "%~dp0.."
start "" /wait /b "%GODOT_EXE%" --headless --path . --script "%TEST_SCRIPT%" --log-file .godot/test.log
set "TEST_EXIT=%ERRORLEVEL%"
if exist ".godot\test.log" type ".godot\test.log"
popd

exit /b %TEST_EXIT%
