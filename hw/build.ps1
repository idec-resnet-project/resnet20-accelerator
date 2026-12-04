param([switch]$NewHardware)
$ErrorActionPreference='Stop'
. "$PSScriptRoot/toolchain.ps1"
& node "$PSScriptRoot/sw/build.js" test; if ($LASTEXITCODE) {throw 'Firmware host tests failed'}
& node "$PSScriptRoot/sw/build.js"; if ($LASTEXITCODE) {throw 'ARM build failed'}
$inputs=if ($NewHardware) {"$PSScriptRoot/../fpga/zedboard/_gen/ps"} else {"$PSScriptRoot/prebuilt"}
$work=Join-Path $PSScriptRoot ('build/boot-'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory $work | Out-Null
Push-Location $work
try {
    Copy-Item "$inputs/zed.xsa","$inputs/zed.bit","$PSScriptRoot/sw/build/inference.elf","$PSScriptRoot/boot/boot.bif" .
    if ($NewHardware) {
        & "$env:XILINX_VITIS/bin/vitis.bat" -s "$PSScriptRoot/boot/fsbl.py" *> fsbl-build.log
        if ($LASTEXITCODE -or !(Select-String -Quiet -Path fsbl-build.log -Pattern BOOT_FSBL_OK)) {throw "FSBL build failed: $work/fsbl-build.log"}
    } else {
        foreach($line in Get-Content "$inputs/SHA256SUMS.txt") {
            $sha,$file=$line -split '  ',2
            if ((Get-FileHash "$inputs/$file").Hash -ne $sha) {throw "Changed baseline: $file"}
        }
        Copy-Item "$inputs/fsbl.elf" .
    }
    & "$env:XILINX_VITIS/bin/bootgen.bat" -arch zynq -image boot.bif -o candidate.bin
    if ($LASTEXITCODE) {throw 'Bootgen failed'}
    & node "$PSScriptRoot/boot/verify.js" candidate.bin fsbl.elf zed.bit inference.elf
    if ($LASTEXITCODE) {throw 'Partition validation failed'}
    Move-Item candidate.bin BOOT.BIN
    Write-Output "Verified SD image: $work/BOOT.BIN"
} finally {Pop-Location}
