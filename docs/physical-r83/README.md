# R8.3 ZedBoard 100 MHz 합성·구현 결과

선언과 `assign`을 분리한 R8.2 최종 RTL을 그대로 R8.3으로 빌드했다. 이전 가속기 체크포인트나 bitstream은 읽지 않았다. 보드 IP 생성 소스 471개는 해시를 확인해 사용했다.

Vivado 2025.1 · xc7z020clg484-1 · ZedBoard 외부 clk Y9, LVCMOS33, 주기 10.000 ns

| 최종 배선 | WNS (ns) | WHS (ns) | 배선 완료/대상 | 내부 미제약 끝점 | LUT | FF | BRAM Tile | DSP |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| R8.3 PS+DMA 통합 | +0.889 | +0.013 | 11899/11899 | 0 | 6064 | 7855 | 59.5 | 1 |
| R8.2 PS+DMA (이전 구현) | +0.889 | +0.013 | 11899/11899 | 0 | 6064 | 7855 | 59.5 | 1 |
| R8.3 가속기 단독 OOC | +0.963 | +0.069 | 3120/3120 | 0 | 1700 | 1793 | 56.5 | 1 |
| R8.2 OOC (이전 구현) | +0.963 | +0.069 | 3120/3120 | 0 | 1700 | 1793 | 56.5 | 1 |

통합 설계의 R8.2 대비 여유 변화: setup 0.000 ns, hold 0.000 ns. 두 R8.3 설계 모두 setup·hold·pulse 실패 끝점과 배선 오류가 0이다. OOC에는 외부 I/O 지연 예산을 주지 않았으므로 내부 레지스터 경로에만 이 수치를 적용한다.

합성 단계에서도 두 설계 모두 오류와 중대 경고는 0건이었다. 일반 경고는 OOC 12건, PS+DMA 7,257건으로 R8.2와 각각 같았다.

통합 설계의 배선 후 DRC: DPOP-2 Warning 1, RTSTAT-10 Warning 1, REQP-165 Advisory 2, REQP-181 Advisory 2. BRAM 비동기 제어 검사 REQP-1839/1840은 0건이다. [통합 DRC](ps/drc.rpt) · [OOC DRC](ooc/drc.rpt). 이 수치는 합성 로그의 일반 경고 수가 아니다.

## Vivado에서 열기

체크포인트·bit/XSA와 `inputs.sha256`은 100 MHz 검증 당시 소스 기준이다. 프로젝트에 연결한 현재 `controller.sv`는 그 뒤 들여쓰기와 줄바꿈만 변경됐다. 기존 구현 파일은 바꾸지 않았다.

[보드용 ps.xpr](../../Vivado/ps/ps.xpr) 또는 [가속기용 ooc.xpr](../../Vivado/ooc/ooc.xpr)을 열면 이 배포본의 RTL을 편집할 수 있다.

프로젝트 루트에서 Vivado Tcl Console에 `open_checkpoint hw/implemented-r83/checkpoints/ps/implemented.dcp`를 입력하면 통합 배선 결과를 볼 수 있다. 합성 결과는 같은 폴더의 `synth.dcp`, 가속기 단독 결과는 `checkpoints/ooc/`에 있다. 체크포인트는 배포 ZIP에 포함했다.

이번 실행의 원래 XPR: `C:\work\r83-route-qa\p\ps.xpr`, `C:\work\r83-route-qa\o\ooc.xpr`. 이 프로젝트는 입력을 고정한 스냅샷을 읽는다. RTL을 수정한 후 다시 빌드할 때는 [재구현 방법](reproduce/REPRODUCE.md)을 따른다.

## 확인할 파일

- PS+DMA: [합성 로그](ps/synthesis.log) · [합성 자원](ps/utilization_synth.rpt) · [구현 로그](ps/implementation.log) · [배선 후 타이밍](ps/timing.rpt) · [배선 상태](ps/route.rpt).
- OOC: [합성 로그](ooc/synthesis.log) · [합성 자원](ooc/utilization_synth.rpt) · [구현 로그](ooc/implementation.log) · [배선 후 타이밍](ooc/timing.rpt).
- [새 bitstream](../../hw/implemented-r83/R8_3-ZedBoard-100MHz.bit) · [새 XSA](../../hw/implemented-r83/R8_3-ZedBoard-100MHz.xsa) · [XSA 내부 bit 대조](ps/package-audit.txt).
- [두 설계의 최악 setup·hold 경로](SUMMARY.md) · [합성 입력 해시](inputs.sha256) · [전체 추론 로그 요약](xsim-summary.log).

XSim에서 30개 명령을 41,389,434클럭에 실행했고, 10개 정수 로짓과 각 명령의 클럭 수가 R8.2 회귀와 일치했다. 이는 RTL 시뮬레이션 결과다. SD 부팅 이미지는 다시 만들지 않았으며 실물 기동·DDR/DMA·추론은 시험하지 않았다.
