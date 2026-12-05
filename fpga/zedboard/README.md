# ZedBoard: Vivado 프로젝트 (R9_A)

R9_A 루트에서 실행한다. Vivado 2025.1의 `vivado.bat`가 PATH에 있어야 한다.

```powershell
pwsh -File fpga/zedboard/project.ps1 top -Build
pwsh -File fpga/zedboard/project.ps1 ooc -Build
pwsh -File fpga/zedboard/project.ps1 check
```

| 프로젝트 | 열 파일 | 최상위 / 제약 |
|---|---|---|
| 팀 기준 합성 | `Vivado/top/top.xpr` | `axi_bottleneck`, 칩 전체 모드 합성. `master.xdc`가 `s_axi_aclk`에 Y9, LVCMOS33, 10 ns를 건다. I/O 222개가 IOB 200개를 넘어 배치는 하지 않는다. |
| 가속기 OOC 배선 | `Vivado/ooc/ooc.xpr` | `axi_bottleneck`, out_of_context. `ooc_100mhz.xdc`는 `s_axi_aclk` 10 ns만 정의한다. |

두 프로젝트 모두 `rtl/profile.f`에서 RTL을 읽는다. 생성기는 기존 `Vivado/top`, `Vivado/ooc`를 덮어쓰지 않는다. `check`는 저장된 두 XPR의 RTL 경로, XDC, top, 합성 모드를 확인한다.

PS7, AXI DMA, fabric.v, ps.tcl, 펌웨어(hw/)는 R9_B에 있다. OOC는 배선 체크포인트에서 BRAM 비동기 제어 DRC(`REQP-1839/1840`)를 검사한다.
