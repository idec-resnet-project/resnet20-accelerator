@echo off
setlocal

rem 배치 파일이 있는 utiles\의 상위 폴더로 이동합니다.
pushd "%~dp0.." || exit /b 1

rem 각 폴더가 있을 때만 내부 파일까지 삭제합니다.
if exist ".Xil\" ( rmdir /s /q ".Xil" )
if exist ".gen\" ( rmdir /s /q ".gen" )
if exist ".srcs\" ( rmdir /s /q ".srcs" )

rem 원래 작업 폴더로 돌아갑니다.
popd
exit /b 0