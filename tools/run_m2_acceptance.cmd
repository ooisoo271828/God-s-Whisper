@echo off
setlocal

call "%~dp0run_tests.cmd" "%~1" res://tests/m2_acceptance_runner.gd
exit /b %ERRORLEVEL%
