@echo off
setlocal
if not "%~2"=="" goto usage
set "PS=powershell.exe"
where pwsh.exe >nul 2>nul && set "PS=pwsh.exe"
if /i "%~1"=="tb_core" goto core
if /i not "%~1"=="tb_axi_bottleneck" goto usage
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0run-perf.ps1" -Case full
exit /b %errorlevel%
:core
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0run-core.ps1"
exit /b %errorlevel%
:usage
echo R8.3: scripts\behav_sim.bat tb_axi_bottleneck ^(ResNet-20^) or tb_core ^(standalone core^) 1>&2
exit /b 2
