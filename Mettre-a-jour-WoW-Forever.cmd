@echo off
setlocal
if exist "%~dp0WoW-Forever-Addon-Updater.exe" goto run
echo Download WoW-Forever-Addon-Updater.exe from the Releases page:
echo https://github.com/4eSRaiden/wow-forever-addon-updater/releases/latest
if "%~1"=="" pause
exit /b 1
:run
"%~dp0WoW-Forever-Addon-Updater.exe" %*
exit /b %errorlevel%
