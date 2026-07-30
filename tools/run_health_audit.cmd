@echo off
setlocal

call "%~dp0run_tests.cmd" "%~1" res://tests/simulation_health_runner.gd
exit /b %ERRORLEVEL%
