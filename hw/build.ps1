param([switch]$NewHardware, [string]$HardwareDir="$PSScriptRoot/../fpga/zedboard/_gen/ps", [string]$ExportName="zed")
$ErrorActionPreference='Stop'
# 도구 경로 설정을 현재 셸에 읽은 뒤 PC 시험과 ARM 빌드를 순서대로 수행한다.
. "$PSScriptRoot/toolchain.ps1"
# 호스트 DMA 모형 시험이 실패하면 ARM 이미지나 부팅 이미지 생성으로 넘어가지 않는다.
& node "$PSScriptRoot/sw/build.js" test; if ($LASTEXITCODE) {throw 'Firmware host tests failed'}
& node "$PSScriptRoot/sw/build.js"; if ($LASTEXITCODE) {throw 'ARM build failed'}
# 기본 실행은 앱만 만든다. R7 보존본이나 R8.1 bit를 새 앱과 묶지 않는다.
if (!$NewHardware) {Write-Output "ARM ELF: $PSScriptRoot/sw/build/inference.elf (no BOOT.BIN generated)"; return}
$inputs=(Resolve-Path -LiteralPath $HardwareDir).Path
foreach ($file in "$ExportName.bit","$ExportName.xsa") {if (!(Test-Path -LiteralPath "$inputs/$file" -PathType Leaf)) {throw "Missing hardware export: $inputs/$file"}}
$bitHash=(Get-FileHash -LiteralPath "$inputs/$ExportName.bit").Hash
if ($bitHash -in 'BB0A5913C1C439AA9CD0DA32BC7C2C1CEE3F254806F0F14E89C4C56F31AB3279','6CC62FAFE9F0A8B4386659B709A02ED9C3A571563B3F82EADAA48D6C8CE584F0') {throw 'Historical R7/R8.1 bitstream is not a new hardware packaging input'}
# 실행마다 GUID 일부를 붙인 폴더를 써서 기존 BOOT.BIN과 FSBL 빌드 로그를 덮어쓰지 않는다.
$work=Join-Path $PSScriptRoot ('build/boot-'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory $work | Out-Null
Push-Location $work
try {
    # Bootgen이 BIF 안의 상대 파일명을 찾도록 하드웨어 파일과 앱 ELF를 같은 작업 폴더에 모은다.
    Copy-Item -LiteralPath "$inputs/$ExportName.xsa" -Destination zed.xsa
    Copy-Item -LiteralPath "$inputs/$ExportName.bit" -Destination zed.bit
    Copy-Item "$PSScriptRoot/sw/build/inference.elf","$PSScriptRoot/boot/boot.bif" .
    # 새 설계는 그 XSA로 Vitis에서 FSBL을 다시 만들고 표준 출력과 오류를 로그에 모은다.
    & "$env:XILINX_VITIS/bin/vitis.bat" -s "$PSScriptRoot/boot/fsbl.py" *> fsbl-build.log
    # 종료 코드가 0이어도 FSBL 검증 완료 표식이 없으면 로그 위치와 함께 실패를 알린다.
    if ($LASTEXITCODE -or !(Select-String -Quiet -Path fsbl-build.log -Pattern BOOT_FSBL_OK)) {throw "FSBL build failed: $work/fsbl-build.log"}
    # 아직 배포 이름을 쓰지 않는다. Bootgen 결과를 candidate.bin으로 만든 뒤 원본 세 파티션과 대조한다.
    & "$env:XILINX_VITIS/bin/bootgen.bat" -arch zynq -image boot.bif -o candidate.bin
    if ($LASTEXITCODE) {throw 'Bootgen failed'}
    # 부트 헤더뿐 아니라 FSBL·PL·ARM 앱의 실제 적재 바이트를 검사한다. 보드에서 부팅하는 시험은 아니다.
    & node "$PSScriptRoot/boot/verify.js" candidate.bin fsbl.elf zed.bit inference.elf
    if ($LASTEXITCODE) {throw 'Partition validation failed'}
    # 후보가 모든 검사를 통과한 경우에만 BOOT.BIN 이름을 붙인다.
    Move-Item candidate.bin BOOT.BIN
    Write-Output "Verified SD image: $work/BOOT.BIN"
# 중간에 예외가 나도 호출 전 작업 디렉터리로 돌아간다.
} finally {Pop-Location}
