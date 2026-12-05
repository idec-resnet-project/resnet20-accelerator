@echo off
setlocal
set "XPR=%~dp0Vivado\top\top.xpr"
if exist "%XILINX_VIVADO%\bin\vivado.bat" (
    call "%XILINX_VIVADO%\bin\vivado.bat" "%XPR%"
) else if exist "C:\Xilinx\2025.1\Vivado\bin\vivado.bat" (
    call "C:\Xilinx\2025.1\Vivado\bin\vivado.bat" "%XPR%"
) else (
    start "" "%XPR%"
)
