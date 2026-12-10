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
    "resnet20-accelerator\tb\on-board\tb.log" ^
    "resnet20-accelerator\hw\read_rtl.tcl"

pushd "%~dp0.." || exit /b 1

if not exist "%OUTPUT_DIR%\" (
    mkdir "%OUTPUT_DIR%" || goto failed
)

for %%D in (%DIRS%) do (
    call :copy_dir "%HW_DIR%\%%~D" "%OUTPUT_DIR%\hw\%%~D" || goto failed
)

call :copy_dir "resnet20-accelerator\rtl" "%OUTPUT_DIR%\rtl" || goto failed

for %%F in (%FILES%) do (
    if exist "%OUTPUT_DIR%\%%~nxF\" goto failed
    if exist "%OUTPUT_DIR%\%%~nxF" (
        del /q "%OUTPUT_DIR%\%%~nxF"
        if exist "%OUTPUT_DIR%\%%~nxF" goto failed
    )
    if exist "%%~F" if not exist "%%~F\" (
        copy /Y "%%~F" "%OUTPUT_DIR%\%%~nxF" || goto failed
    )
)

popd
exit /b 0

:copy_dir
if exist "%~2\" (
    rmdir /s /q "%~2" || exit /b 1
)
if not exist "%~1\" exit /b 0
xcopy "%~1" "%~2" /E /H /I /Y
if errorlevel 2 exit /b 1
exit /b 0

:failed
popd
exit /b 1
