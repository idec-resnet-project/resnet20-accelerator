@echo off
setlocal

set DIRS=^
    ".Xil" ^
    ".gen" ^
    ".srcs"

set FILES=^
    "bd.log" ^
    "bd.jou" ^
    "bd_gen_bitstrean.log" ^
    "bd_gen_bitstrean.jou"

pushd "%~dp0.." || exit /b 1

for %%D in (%DIRS%) do (
    if exist "%%~D\" (
        rmdir /s /q "%%~D"
    )
)

for %%F in (%FILES%) do (
    if exist "resnet20-accelerator\hw\log\%%~F" if not exist "resnet20-accelerator\hw\log\%%~F\" (
        del /q "resnet20-accelerator\hw\log\%%~F"
    )
)

popd
exit /b 0