# ZedBoard 부팅과 펌웨어

**SD 부팅:** `prebuilt/BOOT.BIN`을 FAT32 SD 카드의 루트에 `BOOT.BIN`으로 복사한다. ZedBoard를 SD 부트 모드로 설정한 뒤 전원을 다시 켠다. UART는 115200 8N1이다. 이 파일은 FSBL, PL bitstream, Cortex-A9 추론 앱을 묶은 배포 이미지다. 배포 파일은 `prebuilt/SHA256SUMS.txt`로 식별한다. 현재 R7 BOOT.BIN SHA-256은 `0835C69826B40CD97756502D8D09D8ED4C17CAE13C838EA3D2E253A11D15ECA7`이다. 이번 배선에서 생성한 bitstream과 XSA를 사용했다. R7 구현 결과와 배포 여부는 [물리 구현 기록](../docs/physical-r7/README.md)을 본다. 오프라인 파티션 검사와 실제 SD 부팅은 별개다. 실제 보드에서 부팅이나 추론 시간을 측정하지 않았다.

**보드 없이 검증:** R7 루트에서 실행한다. `verify.js`는 부트 헤더, 세 파티션 체크섬과 입력 파일의 실제 페이로드 바이트를 확인한다.

```powershell
node hw/boot/verify.js hw/prebuilt/BOOT.BIN hw/prebuilt/fsbl.elf hw/prebuilt/zed.bit hw/prebuilt/inference.elf
pwsh -File hw/build.ps1
```

두 번째 명령은 C host test, 모델 패킷 확인, ARM 앱 빌드, Bootgen, 파티션 검사를 순서대로 실행한다. 기본값은 `prebuilt/SHA256SUMS.txt`와 대조한 기존 FSBL과 하드웨어를 사용한다. 새 이미지는 출력에 표시되는 `hw/build/boot-*/BOOT.BIN`에 저장한다. `prebuilt/`는 수정하지 않는다. Windows PowerShell 7, Node.js, Vivado/Vitis 2025.1 설치가 필요하다. `vivado.bat`를 PATH에 넣고, 도구 위치가 기본값과 다르면 `XILINX_VITIS`, `ARM_CC`, `CC`를 지정한다. 여러 빌드를 동시에 실행하지 않는다.

패킹 전에 Toy와 전체 ResNet-20의 입력 HEX, 가중치, 실수 기준 로짓, `model_program.svh`를 `tb/libs/models/<모델>/`의 파일과 바이트 단위로 대조한다. `fixtures/replay.txt`의 `raw=`는 TB의 `data/reference_r6_q510.txt`와 부호 있는 정수 값으로 비교한다. 실수 기준(SNR·top-1)을 정수 기준으로 환산하지 않는다. 어느 한쪽만 바뀌면 새 패킷을 쓰기 전에 실패한다. `node verification/integration/pack-fixtures.js`로 원본을 건드리지 않고 재현할 수 있다.

- `sw/`: 추론 C 코드, 시작 코드, DDR 링커 스크립트, host test, 패킷 생성기. `sw/fixtures/`에는 Toy 및 ResNet20 입력, 가중치, 명령과 기대 결과가 들어 있다. 고정된 기본 입력을 재현하는 빌드다.
- `boot/`: BIF, FSBL 생성 스크립트와 파티션 검사기. [PS 프로젝트](../fpga/zedboard/README.md)를 `-Build`로 구현한 뒤 `pwsh -File hw/build.ps1 -NewHardware`를 실행하면 새 XSA와 bitstream을 대조하고 임시 Vitis 워크스페이스에서 맞는 FSBL을 만든다.
- `prebuilt/`: SD 이미지와 검증·재패키징용 입력이다. `.bit`, `.xsa`, 두 `.elf`, `ps7_init.tcl`, SHA256 목록을 ZIP에 함께 넣는다. 패킹 검사를 통과해도 배포 이미지가 바뀌지는 않는다. 새 빌드가 같은 이미지인지 확인하려면 출력된 `BOOT.BIN`의 SHA-256을 배포 목록과 대조한다.
- `run_jtag.tcl`: **실제 보드에 연결한 경우만** 사용한다. JTAG 부트 모드, PROG USB 연결 후 `xsct hw/run_jtag.tcl`을 실행하면 보드를 리셋하고 보존본을 프로그램한다. 이번 오프라인 검사에서는 실행하지 않았다.

ZIP에서 `hw/build/`와 `hw/sw/build/`는 제외한다. `hw/sw/fixtures/*/weight.bin`과 `hw/prebuilt/BOOT.BIN`은 생성 캐시가 아니므로 제외하지 않는다.
