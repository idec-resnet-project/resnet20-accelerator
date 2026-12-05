# Prefer configured installation or infer sibling tools from Vivado on PATH.
# PATH에서 찾은 vivado.bat의 실제 디렉터리를 기준으로 같은 설치 트리의 도구를 찾는다.
$vivadoBin=(Get-Command vivado.bat -ErrorAction Stop).Source | Split-Path
$vivado=Split-Path $vivadoBin
# 사용자가 지정한 Vitis·ARM·호스트 컴파일러 경로는 그대로 두고 비어 있는 값만 아래에서 채운다.
if (!$env:XILINX_VITIS) {$env:XILINX_VITIS=Join-Path (Split-Path $vivado) 'Vitis'}
# ARM_CC는 보드용 Cortex-A9 ELF를 만드는 크로스 컴파일러다. 호스트 시험용 CC와 다르다.
if (!$env:ARM_CC) {$env:ARM_CC=Join-Path $env:XILINX_VITIS 'gnu/aarch32/nt/gcc-arm-none-eabi/bin/arm-none-eabi-gcc.exe'}
# CC가 없을 때만 Vivado에 포함된 Windows용 MinGW gcc 후보 중 마지막 항목의 경로를 쓴다.
if (!$env:CC) {$env:CC=(Get-ChildItem "$vivado/tps/mingw/*/win64.o/nt/bin/gcc.exe"|Select-Object -Last 1).FullName}
