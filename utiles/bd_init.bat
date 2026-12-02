@echo off
setlocal

rem 배치 파일이 있는 utiles\의 상위 폴더로 이동합니다.
pushd "%~dp0.." || exit /b 1

rem 각 폴더가 있을 때만 내부 파일까지 삭제합니다.
if exist ".Xil\" ( rmdir /s /q ".Xil" )
if exist ".gen\" ( rmdir /s /q ".gen" )
if exist ".srcs\" ( rmdir /s /q ".srcs" )
if exist "hw\block_design.bit" ( del /f /q "hw\block_design.bit" )
if exist "hw\block_design.xsa" ( del /f /q "hw\block_design.xsa" )
if exist "hw\timing_summary.rpt" ( del /f /q "hw\timing_summary.rpt" )
if exist "hw\utilization.rpt" ( del /f /q "hw\utilization.rpt" )


rem 원래 작업 폴더로 돌아갑니다.
popd
exit /b 0