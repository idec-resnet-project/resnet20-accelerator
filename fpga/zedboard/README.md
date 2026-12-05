# ZedBoard: Vivado 프로젝트

R8.3 프로젝트 루트에서 실행한다. Vivado 2025.1의 `vivado.bat`가 PATH에 있어야 한다. ZIP을 풀 때는 Windows 경로 길이 제한을 피할 수 있도록 짧은 경로를 권장한다.

```powershell
pwsh -File fpga/zedboard/project.ps1 ooc
pwsh -File fpga/zedboard/project.ps1 ps
pwsh -File fpga/zedboard/project.ps1 check
```

| 프로젝트 | Vivado에서 열 파일 (`fpga/zedboard/` 기준) | 최상위 / 제약 |
|---|---|---|
| 가속기 OOC | `_gen/ooc/ooc.xpr` | `axi_bottleneck`. `ooc_100mhz.xdc`는 `s_axi_aclk` 10 ns만 정의하며 물리 핀을 지정하지 않는다. |
| ZedBoard PS + DMA | `_gen/ps/ps.xpr` | `sys_wrapper`. `master.xdc`는 보드 입력 `clk`에 Y9, LVCMOS33, 10 ns를 적용한다. |

두 프로젝트 모두 `rtl/profile.f` 한 곳에서 RTL을 읽는다. 목록의 경로는 저장소 루트 기준이다. PS 설계는 `fabric.v`와 로컬 ZedBoard 프리셋을 더한다. PS GP0에서 DMA(`0x40400000`)와 가속기(`0x60000000`)를 제어하고, DMA는 HP0을 통해 DDR에 접근한다. PL과 AXI 클록은 PS FCLK가 아니라 Y9의 100 MHz 발진기다. 보드 XDC는 기존 사용자 파일과 바이트 단위로 동일하다.

`check`는 저장된 두 XPR을 읽기 전용으로 열어 RTL의 실제 경로, XDC, top, PS 블록 설계를 확인한다. `pwsh -File fpga/zedboard/test.ps1`은 보드 없이 XSim에서 fabric의 AXI 핸드셰이크를 검사한다. 보드 파일을 GUI가 찾지 못하면 Vivado Tcl Console에서 프로젝트를 열기 전에 `set_param board.repoPaths [list [file normalize fpga/zedboard/boards]]`를 프로젝트 루트 기준으로 실행한다.

**구현:** 새로 푼 복사본에서 프로젝트 생성 명령에 `-Build`를 붙인다. OOC는 배선까지, PS는 bitstream 생성과 클록·타이밍 검사를 거쳐 `_gen/ps/zed.bit`, `_gen/ps/zed.xsa`까지 만든다. 생성기는 기존 프로젝트를 덮어쓰지 않는다. 이미 XPR이 있으면 그대로 열고, 새 구현은 새 복사본에서 시작한다. 빌드 산출물과 로그는 `_gen/` 안에만 둔다.

배포 ZIP에는 이 디렉터리의 소스, 보드 프리셋과 XDC를 넣고 `_gen/` 전체는 제외한다. 기본 SD 이미지와 펌웨어 빌드는 [hw/README.md](../../hw/README.md)를 참조한다.

R8.3 최종 RTL의 합성·배선과 bit/XSA 근거는 [이번 물리 구현 기록](../../docs/physical-r83/README.md)에 있다. R7 보존 기록과 구분한다.

OOC도 배선이 끝난 체크포인트에서 BRAM 비동기 제어 DRC(`REQP-1839/1840`)를 검사한다. 타이밍을 만족해도 이 경고가 남으면 성공으로 처리하지 않는다.
