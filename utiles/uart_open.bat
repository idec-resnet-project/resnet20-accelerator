@echo off
setlocal

if "%~1"=="" (
    echo Usage: %~nx0 COM3 [--count 100] [--baud 115200] [--output resnet20-accelerator/tb/on-board/tb.log]
    exit /b 1
)

set "UART_PYTHON=%~dp0..\.venv\Scripts\python.exe"
"%UART_PYTHON%" -c "import serial; from PIL import Image" >nul 2>&1 || (
    echo Run install.bat to set up the Python virtual environment first.
    exit /b 1
)

start "UART Testbench" /D "%~dp0.." cmd.exe /d /s /k ""%UART_PYTHON%" "resnet20-accelerator\tb\on-board\tb.py" %*"
exit /b %errorlevel%
