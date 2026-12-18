@echo off
setlocal
set "TOOL_CHECK_FAILED=0"

echo ----------------------- GNU Make
powershell.exe -NoProfile -Command "(Get-Command make.exe -ErrorAction Stop).FileVersionInfo.ProductVersion" || set "TOOL_CHECK_FAILED=1"

echo.
echo ----------------------- Vivado
for %%P in (vivado.bat) do call "%%~dp$PATH:Ploader.bat" -exec prodversion Vivado || set "TOOL_CHECK_FAILED=1"

echo.
echo ----------------------- Vitis
for %%P in (vitis.bat) do call "%%~dp$PATH:Ploader.bat" -exec prodversion Vitis || set "TOOL_CHECK_FAILED=1"

echo.
echo ----------------------- XSCT
call xsct.bat -eval "puts [version]" || set "TOOL_CHECK_FAILED=1"

echo.
echo ----------------------- Bootgen
call bootgen.bat -help | findstr /i /c:"Xilinx Bootgen" || set "TOOL_CHECK_FAILED=1"

echo.
echo ----------------------- xvlog
call xvlog.bat --version || set "TOOL_CHECK_FAILED=1"
del /q "xvlog.log" "xvlog.pb" >nul 2>&1

echo.
echo ----------------------- xelab
call xelab.bat --version || set "TOOL_CHECK_FAILED=1"
del /q "xelab.log" "xelab.pb" >nul 2>&1

echo.
echo ----------------------- xsim
call xsim.bat --version || set "TOOL_CHECK_FAILED=1"
del /q "xsim.log" "xsim.pb" >nul 2>&1

echo.
echo ----------------------- xsc
call xsc.bat --version || set "TOOL_CHECK_FAILED=1"
del /q "xsc.log" "xsc.pb" >nul 2>&1

echo.
echo ----------------------- Python
set "VENV_DIR=%~dp0.venv"
set "VENV_PYTHON=%VENV_DIR%\Scripts\python.exe"
set "VENV_PENDING=%VENV_DIR%\.install-pending"

if exist "%VENV_DIR%\pyvenv.cfg" if exist "%VENV_PYTHON%" if not exist "%VENV_PENDING%" goto :existing_venv

set "PYTHON_EXE=%~1"

if not defined PYTHON_EXE (
    rem Exclude the Microsoft Store alias returned by where.exe.
    for /f "delims=" %%P in ('where.exe python.exe 2^>nul ^| findstr.exe /i /v /l /c:"\Microsoft\WindowsApps\python.exe"') do if not defined PYTHON_EXE set "PYTHON_EXE=%%P"
)

if not defined PYTHON_EXE (
    for /f "delims=" %%P in ('py.exe -3 -c "import sys; print(sys.executable)" 2^>nul') do set "PYTHON_EXE=%%P"
)

if not defined PYTHON_EXE (
    for /f "delims=" %%P in ('uv.exe --no-cache python find --managed-python --no-python-downloads 2^>nul') do set "PYTHON_EXE=%%P"
)

if not defined PYTHON_EXE (
    echo ERROR: No Python interpreter found. Pass the full path to python.exe as the first argument. 1>&2
    exit /b 1
)

"%PYTHON_EXE%" --version || exit /b 1

echo.
echo ----------------------- Python virtual environment

if not exist "%VENV_DIR%\" (
    mkdir "%VENV_DIR%" || exit /b 1
)

type nul > "%VENV_PENDING%" || exit /b 1

"%PYTHON_EXE%" -m venv "%VENV_DIR%" || exit /b 1
"%VENV_PYTHON%" -m pip install pyserial Pillow || exit /b 1

del /q "%VENV_PENDING%" || exit /b 1

goto :cifar_dataset

:existing_venv
"%VENV_PYTHON%" --version || exit /b 1
echo Python virtual environment already exists. Skipping setup.

:cifar_dataset
echo.
echo ----------------------- CIFAR-10 test dataset

"%VENV_PYTHON%" -c "import pyarrow.parquet" >nul 2>&1 || (
    "%VENV_PYTHON%" -m pip install pyarrow || exit /b 1
)

"%VENV_PYTHON%" "%~dp0utiles\get_CIFAR_dataset.py" || exit /b 1

:result
echo.
echo -----------------------

if "%TOOL_CHECK_FAILED%"=="1" (
    echo Result : FAIL ^(tool version check^)
    exit /b 1
)

echo Result : PASS
exit /b 0