# R8.2 full ResNet-20 firmware QA

- Source tree: `C:\work\SingleMAC-R8_2-hoseop-acc48`. Durable test ELF: `C:\work\r82-resnet-qa\fw\R8_2-resnet20.elf`. Build output: `hw/sw/build/inference.elf`.
- ELF: 564,780 bytes; SHA-256 `19E79B65E679CD3D0A42BC9D80444C183EAF8FB7577105F5B64C28169048752B`. Default rebuild produced the same hash. ELF32 little-endian ARM EXEC, Cortex-A9, EABI5 soft-float, entry `0x01001000`. `report` remains at `0x01000000` (168 bytes); `.rodata` contains the exact 32-byte-aligned ResNet payload at `0x010030e0`. Only model table: `resnet20_cmd`, 960 bytes (30 × 32). No Toy model symbol.
- Packet SHA-256 `9397CEB0EE9AFA272FABB86029C5ACA1A7E0661C989480A06BD5E23BF8979D3F` (549,524 bytes). DMA words feature/kernel/bias/result = 3,072/270,896/794/10. Total transfer = 549,544 bytes. Model plan starts at `0x009f7c01`, ends at `0x02400042`. Exact reference logits: `-4206 -1441 1780 6336 -1278 -612 -2693 326 565 1232`, top-1 = 3.
- `pack-fixtures.log`: ResNet-only build with neither Toy tree nor the historical mixed replay/manifest present. Five independent TB modifications rejected before output (input, weight, float reference, command program and signed integer reference).
- `host.log`: PASS, 30 commands, one RX armed before FC, exact route/byte totals. Compiled firmware reported the expected code for timeout, DMA, core, echo, routing, bounds, short RX, score, stalled clock, dirty core, halted DMA, and stuck DMA reset. This mock supplies oracle outputs; it does not execute accelerator arithmetic or measure hardware time.
- `readelf.txt`, `symbols.txt`, `arm-build.log`, `default-build.log`: ELF properties, aligned embedded bytes and reproducible default build; `reject-r7.log`: `-NewHardware` refused the archived R7 bit before Bootgen or any board access. All six historical R7 hashes and its original boot partitions were rechecked (`r7-hashes.log`, `r7-partitions.log`).

## Reproduce from the source tree (PowerShell 7)

```powershell
. ./hw/toolchain.ps1
node verification/integration/pack-fixtures.js
node hw/sw/build.js test
node hw/sw/build.js
Get-FileHash hw/sw/build/inference.elf,hw/sw/build/pack.bin
$bin = Split-Path $env:ARM_CC
& "$bin/arm-none-eabi-readelf.exe" -h -l -A hw/sw/build/inference.elf
& "$bin/arm-none-eabi-nm.exe" -n -S hw/sw/build/inference.elf
# Default host + ELF wrapper (never packages historical hardware):
pwsh -File hw/build.ps1
```

Build tools: Node v24.21.0, native GCC 8.3.0, Xilinx bare-metal ARM GCC 13.3.0. JTAG preflight refused both missing arguments and the archived R7 directory in plain Tcl before hardware commands. No FPGA, JTAG connection, Vivado implementation, actual SD boot or board measurement was used. No new FSBL/BOOT is claimed here. After the physical package audit passes, use `pwsh -File hw/build.ps1 -NewHardware -HardwareDir <accepted-dir> -ExportName R8_2-ZedBoard-100MHz` with the same-stem XSA and bit. The standard generated `zed.xsa`/`zed.bit` pair needs no `-ExportName`. This builds a new FSBL, checks its hardware source, verifies all three Bootgen partitions, and writes only to a new `hw/build/boot-<id>/` directory. Do not substitute R7 or R8.1 exports.
