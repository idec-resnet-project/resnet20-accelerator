# R8.1 물리 구현 · ZedBoard 100 MHz

Vivado 2025.1, xc7z020clg484-1에서 검증했어요. [합성 입력 15개 해시](../../verification/controller-r81/rtl.sha256) 중 컨트롤러는 B8F70E03…607E7이에요. 클럭 주기는 10.000 ns예요.

| 배선 대상 | setup / hold 최악 여유 | 완료 / 대상 nets | LUT / FF | BRAM 타일 / DSP |
|---|---:|---:|---:|---:|
| 가속기 OOC | +0.920 / +0.070 ns | 2947 / 2947 | 1634 / 1707 | 56.5 / 1 |
| PS + DMA + 가속기 | +1.020 / +0.011 ns | 11731 / 11731 | 5997 / 7753 | 59.5 / 1 |

두 설계 모두 setup·hold 누적 위반, 배선 오류, 내부 미제약 끝점은 0이에요. OOC는 경계 I/O 지연 예산을 걸지 않았으므로 외부 인터페이스 타이밍을 따로 보장하지 않아요. PS 통합에서는 Y9 / LVCMOS33 클럭과 보드 제약을 적용했어요. DRC가 완전히 0인 것은 아니에요: OOC DRC DPOP-2 Warning 1; DRC ZPS7-1 Warning 1; PS DRC DPOP-2 Warning 1; DRC RTSTAT-10 Warning 1; DRC REQP-165 Advisory 2; DRC REQP-181 Advisory 2. BRAM 비동기 제어 REQP-1839/1840은 0건이에요.

- **OOC 원본 보고서:** [signoff](ooc/gate.txt) · [setup](ooc/setup.rpt) · [hold](ooc/hold.rpt) · [배선](ooc/route.rpt) · [DRC](ooc/drc.rpt)
- **보드 원본 보고서:** [signoff](ps/gate.txt) · [setup](ps/setup.rpt) · [hold](ps/hold.rpt) · [배선](ps/route.rpt) · [DRC](ps/drc.rpt)
- **새 보드 출력:** [bitstream](../../hw/implemented-r81/R8_1-ZedBoard-100MHz.bit) · [XSA](../../hw/implemented-r81/R8_1-ZedBoard-100MHz.xsa) · [SHA-256](../../hw/implemented-r81/sha256.txt). XSA 내부의 bit와 외부 bit 파일이 일치해요.

보드 IP 생성 중 설치 Tcl 읽기 오류가 있어 기존 PS7·DMA 보드 IP의 **생성 소스**를 사용했어요. [출처](seed-origin.txt)와 [해시](seed.sha256)를 남겼어요. 기존 가속기 RTL·합성 체크포인트·bit·XSA는 그 입력으로 사용하지 않았어요. 현재 RTL과 fabric으로 통합 합성을 새로 하고 그 합성 결과를 배치·배선했어요. 기존 hw/prebuilt의 R7 BOOT.BIN과 이번 bit/XSA는 구분하세요. 새 SD 부트 이미지 생성, 실보드 부팅·추론·전력 측정은 하지 않았어요.

로컬 실행 경로 및 재현 조건은 [실행 기록](REPRODUCE.md)에, bit/XSA 대조는 [패키지 감사](ps/package-audit.txt)에 남겨 두었어요.
