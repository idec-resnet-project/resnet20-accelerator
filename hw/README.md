# ZedBoard 펌웨어: 전체 ResNet-20 (R8.3 하드웨어, R8.2 부팅 이미지)

R8.3은 R8.2와 같은 HDL이라 ARM 앱 소스는 그대로 쓴다. 단, R8.3용 BOOT.BIN은 아직 만들지 않았다. 현재 ARM 앱은 고정 입력 하나를 전체 ResNet-20으로 처리한다. 첫 명령은 32×32×3 입력(`0x009f7c01`), 30번째는 FC 출력(`0x02400042`)이다. Toy 명령과 데이터는 ARM ELF에 넣지 않는다. `prebuilt/BOOT.BIN`과 `prebuilt/inference.elf`는 Toy를 먼저 실행하던 **R7 보존본**이다. R8.2용으로 사용하지 않는다.

R8.3 합성·구현 산출물: [bitstream](implemented-r83/R8_3-ZedBoard-100MHz.bit) · [XSA](implemented-r83/R8_3-ZedBoard-100MHz.xsa) · [보고서](../docs/physical-r83/README.md). SD용 부팅 이미지와 실물 보드 시험은 이번 작업 범위에 없다.

R8.2 배포 파일(기록): [R8.2 BOOT.BIN](sw/release-r82/BOOT.BIN) · [ARM ELF](sw/release-r82/inference.elf) · [SHA-256](sw/release-r82/SHA256SUMS.txt) · [R8.2 bitstream](implemented-r82/R8_2-ZedBoard-100MHz.bit) · [R8.2 XSA](implemented-r82/R8_2-ZedBoard-100MHz.xsa). 같은 하드웨어로 생성한 FSBL과 ARM 앱을 묶었으며, 보드 없이 세 파티션을 대조했다.

## 보드 없이 빌드·검증

프로젝트 루트에서 실행한다. Windows PowerShell 7, Node.js, Vivado/Vitis 2025.1의 GCC를 사용한다. `vivado.bat`를 PATH에 두고 필요하면 `CC`, `ARM_CC`, `XILINX_VITIS`를 지정한다.

```powershell
node verification/integration/pack-fixtures.js
pwsh -File hw/build.ps1
Get-FileHash hw/sw/build/inference.elf -Algorithm SHA256
```

첫 명령은 Toy가 없는 임시 폴더에서 ResNet 패킹과 잘못된 TB 입력 5종의 거부를 확인한다. 두 번째 명령은 C 호스트 시험, ARM 빌드, ELF 진입점과 적재할 패킷의 바이트·정렬을 검사한다. 기본 출력은 `hw/sw/build/inference.elf`이며 FSBL·BOOT.BIN은 만들지 않는다. 호스트 정상 경로는 명령 30개, 송신 549,524바이트, 수신 20바이트다. 오류 주입 12종은 DMA·코어·타이머·점수·리셋 등의 실패 처리를 확인한다. 보드 연산이나 처리 속도를 측정하는 시험은 아니다.

현재 패커는 `sw/fixtures/resnet20/sha256.txt`와 같은 디렉터리의 `replay.txt`를 읽는다. replay는 기존 기록에서 ResNet의 30개 명령과 10개 정수 로짓만 분리한 것이며, 새로운 보드 실행 결과가 아니다. 명령·입력·가중치·실수 기준은 `tb/libs/models/resnet20/`와 바이트 단위로 대조하고, 정수 로짓은 TB의 `data/reference_r6_q510.txt`와 비교한다. `sw/fixtures/toy/`, 상위 `sw/fixtures/{replay,sha256}.txt`는 R7 기록으로 남겨 두되 새 패킹이나 실행에서는 읽지 않는다. DDR 디버거 보고서는 기존 42워드 배치를 유지한다. 슬롯 0은 비우고 ResNet 결과만 슬롯 1(워드 26부터)에 기록한다.

## R8.3용 SD/JTAG 이미지가 필요할 때

물리 구현을 통과한 **같은 R8.3 ZedBoard PS+DMA 설계**에서 내보낸 같은 이름의 `.bit`과 `.xsa`가 모두 있어야 한다. `-ExportName` 기본값은 `zed`다. 아래 명령은 하드웨어를 합성하지 않는다. `-HardwareDir`을 생략하면 `fpga/zedboard/_gen/ps/`에서 찾는다.

```powershell
pwsh -File hw/build.ps1 -NewHardware -HardwareDir hw/implemented-r83 -ExportName R8_3-ZedBoard-100MHz
```

`hw/boot/fsbl.py`는 외부 bit와 XSA 안의 bit가 일치하는지 확인하고, 해당 XSA로 FSBL을 새로 만든다. Bootgen과 세 파티션 검증이 성공하면 새 디렉터리 `hw/build/boot-<id>/BOOT.BIN`에 저장한다. SD 부팅에는 **이 BOOT.BIN**을 FAT32 SD 루트에 복사한다. JTAG는 실제 보드에서만 `xsct hw/run_jtag.tcl hw/build/boot-<id>`를 실행한다. 같은 패키지의 bit, XSA에서 꺼낸 `ps7_init.tcl`, ARM ELF를 사용한다. UART는 115200 8N1이다. 패키지 검증은 실제 SD 부팅이나 추론 성공을 뜻하지 않는다.

## R7 보존본 확인

`hw/prebuilt/`는 수정하지 않는다. 기존 R7 BOOT.BIN의 SHA-256은 `0835C69826B40CD97756502D8D09D8ED4C17CAE13C838EA3D2E253A11D15ECA7`이다. 나머지 파일은 `prebuilt/SHA256SUMS.txt`에서 확인할 수 있다. 다음 명령은 R7 보존본만 읽는다.

```powershell
node hw/boot/verify.js hw/prebuilt/BOOT.BIN hw/prebuilt/fsbl.elf hw/prebuilt/zed.bit hw/prebuilt/inference.elf
```
