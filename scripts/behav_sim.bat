@echo off
setlocal
if not "%~2"=="" goto usage
set "PS=powershell.exe"
where pwsh.exe >nul 2>nul && set "PS=pwsh.exe"
if /i "%~1"=="tb_core" goto core
set "suite="
if /i "%~1"=="tb_axi_bottleneck" set "suite=full"
for %%s in (toy partial conv1x1 conv3x3 conv3x3stride stepbystep) do if /i "%~1"=="tb_axi_bottleneck_%%s" set "suite=%%s"
if not defined suite goto usage
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0run-perf.ps1" -Case %suite%
exit /b %errorlevel%
:core
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0run-core.ps1"
exit /b %errorlevel%
:usage
echo Usage: scripts\behav_sim.bat tb_core ^| tb_axi_bottleneck ^| tb_axi_bottleneck_toy 1>&2
exit /b 2
