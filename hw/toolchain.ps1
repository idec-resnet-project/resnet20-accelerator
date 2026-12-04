# Prefer configured installation or infer sibling tools from Vivado on PATH.
$vivadoBin=(Get-Command vivado.bat -ErrorAction Stop).Source | Split-Path
$vivado=Split-Path $vivadoBin
if (!$env:XILINX_VITIS) {$env:XILINX_VITIS=Join-Path (Split-Path $vivado) 'Vitis'}
if (!$env:ARM_CC) {$env:ARM_CC=Join-Path $env:XILINX_VITIS 'gnu/aarch32/nt/gcc-arm-none-eabi/bin/arm-none-eabi-gcc.exe'}
if (!$env:CC) {$env:CC=(Get-ChildItem "$vivado/tps/mingw/*/win64.o/nt/bin/gcc.exe"|Select-Object -Last 1).FullName}
