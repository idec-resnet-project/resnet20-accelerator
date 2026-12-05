@echo off
setlocal

set "OUTPUT_DIR=result"
set "HW_DIR=resnet20-accelerator\hw"

set DIRS=^
    "report" ^
    "vitis\application\src"

set FILES=^
    "%HW_DIR%\block_design.bit" ^
    "%HW_DIR%\block_design.xsa" ^
    "%HW_DIR%\BOOT.BIN" ^
    "resnet20-accelerator\tb\on-board\tb.log"

pushd "%~dp0.." || exit /b 1

if not exist "%OUTPUT_DIR%\" mkdir "%OUTPUT_DIR%"

for %%D in (%DIRS%) do (
    if exist "%HW_DIR%\%%~D\" (
        xcopy "%HW_DIR%\%%~D" "%OUTPUT_DIR%\hw\%%~D" /E /H /I /Y
    )
)

if exist "resnet20-accelerator\rtl\" xcopy "resnet20-accelerator\rtl" "%OUTPUT_DIR%\rtl" /E /H /I /Y

for %%F in (%FILES%) do (
    if exist "%%~F" if not exist "%%~F\" (
        copy /Y "%%~F" "%OUTPUT_DIR%\%%~nxF"
    )
)

popd
exit /b 0
