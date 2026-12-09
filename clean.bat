@echo off
setlocal

pushd "%~dp0"
make output
popd

set "ROOT=%~dp0"
set "PROJECT_DIR=%ROOT%resnet20-accelerator"
set "HW_DIR=%PROJECT_DIR%\hw"
set "VITIS_DIR=%HW_DIR%\vitis"
set "PLUGINS=%VITIS_DIR%\.metadata\.plugins"

set DIRS=^
    "%ROOT%.Xil" ^
    "%ROOT%.gen" ^
    "%ROOT%.srcs" ^
    "%ROOT%.log" ^
    "%ROOT%.vscode" ^
    "%ROOT%xsim.dir" ^
    "%HW_DIR%\log\reports" ^
    "%HW_DIR%\block_design\hdl" ^
    "%HW_DIR%\block_design\hw_handoff" ^
    "%HW_DIR%\block_design\sim" ^
    "%HW_DIR%\block_design\synth" ^
    "%VITIS_DIR%\debug_hw" ^
    "%VITIS_DIR%\platform\.log" ^
    "%VITIS_DIR%\platform\logs" ^
    "%ROOT%utiles\__pycache__" ^
    "%ROOT%utiles\scripts\__pycache__" ^
    "%PROJECT_DIR%\pre\core\golden_ref\__pycache__" ^
    "%PROJECT_DIR%\pre\models\resnet20\__pycache__" ^
    "%PROJECT_DIR%\pre\models\toy\__pycache__" ^
    "%PROJECT_DIR%\tb\on-board\__pycache__"

set FILES=^
    "%ROOT%*.log" ^
    "%ROOT%*.jou" ^
    "%ROOT%*.wdb" ^
    "%ROOT%*.vcd" ^
    "%ROOT%*.pb" ^
    "%HW_DIR%\aie_primitive.json" ^
    "%HW_DIR%\uart.log" ^
    "%HW_DIR%\log\*.log" ^
    "%HW_DIR%\log\*.jou" ^
    "%HW_DIR%\log\vitis_boot.bif" ^
    "%VITIS_DIR%\.analytics" ^
    "%VITIS_DIR%\IDE.log" ^
    "%VITIS_DIR%\.metadata\.log" ^
    "%PLUGINS%\org.eclipse.cdt.core\.log" ^
    "%PLUGINS%\org.eclipse.cdt.core\*.pdom" ^
    "%PLUGINS%\org.eclipse.cdt.ui\*.log"

set BUILD_DIRS=^
    "%VITIS_DIR%\application\Debug" ^
    "%VITIS_DIR%\application\Release" ^
    "%VITIS_DIR%\application_system\Debug" ^
    "%VITIS_DIR%\application_system\Release"

for %%D in (%DIRS%) do (
    if exist "%%~D\" rmdir /s /q "%%~D"
)

for %%F in (%FILES%) do (
    if exist "%%~F" del /q "%%~F"
)

for %%D in (%BUILD_DIRS%) do (
    if exist "%%~D\" call :clean_build "%%~D"
)

exit /b

:clean_build
for /r "%~1" %%F in (*.o *.d *.elf *.elf.size *.map) do (
    if exist "%%~fF" del /q "%%~fF"
)
exit /b
