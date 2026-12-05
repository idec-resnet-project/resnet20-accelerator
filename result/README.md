# 9_A 결과: 팀 기준 top(axi_bottleneck)

PS·DMA·fabric 래퍼를 빼고 팀 기준 top인 `axi_bottleneck`을 그대로 합성했다. RTL은 R8.3과 같고, TB의 DUT 파라미터만 합성 기본값(FB 14, KB 16, BB 6)에 맞췄다.

| 파일 | 내용 |
|---|---|
| [9_A_1_Synthesis_Utilization_top_axi_bottleneck.png](9_A_1_Synthesis_Utilization_top_axi_bottleneck.png) | 팀 비교용 표. Vivado 합성 Utilization (`Vivado/top`) |
| [9_A_2_OOC_100MHz_Implementation_Timing.png](9_A_2_OOC_100MHz_Implementation_Timing.png) · [9_A_3_...Utilization.png](9_A_3_OOC_100MHz_Implementation_Utilization.png) | 100 MHz OOC 배선 결과 (`Vivado/ooc`) |
| [50MHz/](50MHz/) | 50 MHz OOC P&R 제약(`ooc_50mhz.xdc`), 실행 Tcl, timing summary·utilization 리포트와 스크린샷 |
| [9_A_SNR_ResNet20.log](9_A_SNR_ResNet20.log) | ResNet-20 전체 XSim. SNR 54.12 dB, 30개 명령, 로짓 10/10 일치 |
| `*_table.png` | 각 캡처에서 표만 잘라낸 원본 해상도 이미지 |
| [reports/](reports/) | 합성·OOC 원본 리포트와 XSim 전체 로그 |

## 팀 비교표 (12/02 회의 기준: SNR 50 dB 이상, Vivado Resource Utilization 표)

| 이름 / 버전 | 측정 대상과 단계 | 클럭 | SNR | WNS | TNS | 위반 수 | LUT | FF | BRAM | DSP |
|---|---|---|---|---|---|---|---|---|---|---|
| 진혁 9_A | top=axi_bottleneck, 합성 | 10 ns | 54.12 dB | 미측정 (합성 추정 +2.114 ns) | 미측정 | 미측정 | 1,757 (3.30%) | 1,793 (1.69%) | 56.5 (40.36%) | 1 (0.45%) |
| 진혁 9_A | axi_bottleneck OOC, P&R | 10 ns (100 MHz) | 54.12 dB | +0.963 ns | 0.000 ns | 0 | 1,700 (3.20%) | 1,793 (1.69%) | 56.5 (40.36%) | 1 (0.45%) |
| **진혁 9_A** | **axi_bottleneck OOC, P&R** | **20 ns (50 MHz)** | 54.12 dB | **+10.482 ns** | **0.000 ns** | **0** | 1,702 (3.20%) | 1,793 (1.69%) | 56.5 (40.36%) | 1 (0.45%) |
| **지혜 v0.6** | **axi_bottleneck OOC, P&R** | **20 ns (50 MHz)** | 52.40 dB | **+2.08 ns** | 미확인 | 0 (보고값) | 약 2.8% | 약 1.2% | 42.5 (30%) | 7 |
| 한설 | top=axi_bottleneck, 합성 | 미확인 | 52.40 dB | 미측정 | 미측정 | 미측정 | 1,351 (2.54%) | 1,347 (1.27%) | 56.5 (40.36%) | 5 (2.27%) |
| 진혁 9_B (참고) | sys_wrapper 전체(PS7+DMA+SmartConnect+가속기), P&R | 10 ns | 54.12 dB | +0.889 ns | 0.000 ns | 0 | 6,064 (11.40%) | 7,855 (7.38%) | 59.5 (42.50%) | 1 (0.45%) |
| 진혁 9_B 안의 가속기 | 위 P&R 결과 중 accel 계층만 | 10 ns | 54.12 dB | 위와 같음 | 위와 같음 | 위와 같음 | 1,716 | 1,783 | 56.5 | 1 |

굵게 표시한 두 줄이 같은 조건(50 MHz, OOC, P&R) 비교다. 지혜와 한설 수치는 각자 공유한 값이다. 지혜 v0.6은 GitHub `controller.sv` 주석의 WNS +2.081 ns와 50 MHz 제약(`axi_bottleneck.xdc` 20 ns)만 원본으로 확인했고 utilization 리포트는 저장소에 없다. 한설은 스크린샷으로 확인했다([합성](team_reference/한설_Utilization.png) · [SNR](team_reference/한설_SNR_sim.png)).

## 기준이 다른 부분

1. **이전 캡처는 9_A 기준이 아니었다.** 처음 9_A 이름으로 찍은 네 장은 `SingleMAC-R8_3`의 PS 프로젝트(top=sys_wrapper)에서 찍은 것이다. LUT 6,471·FF 7,958·BRAM 59.5에는 PS7, AXI DMA, SmartConnect 두 개가 들어 있고, BRAM 3개는 DMA FIFO다. 이 값은 9_B(보드 전체) 기준이라 가속기만 잰 팀원 수치와 같은 줄에 놓을 수 없다.
2. **SNR 시뮬레이션 설정이 합성 설정과 달랐다.** 기존 TB는 FB 주소 폭을 16으로 두고 돌렸고 합성은 14였다. TB를 14로 맞춰 다시 돌렸고 SNR 54.12 dB, 정수 로짓 10/10이 그대로 나왔다. 총 클럭은 41,389,434에서 41,389,461로 27클럭 차이가 난다.
3. **팀 안에서도 클럭이 둘이다.** 팀 main의 `master.xdc`는 10 ns(100 MHz)이고, 현건·지혜 브랜치의 `axi_bottleneck.xdc`는 20 ns(50 MHz)다. 그래서 50 MHz OOC 결과를 따로 만들어 `50MHz/`에 넣었다.
4. **합성과 P&R 수치는 섞지 않는다.** 한설 값은 합성 단계라 타이밍이 없다. 같은 RTL에서도 LUT가 합성 1,757, OOC 배선 후 1,700으로 달라진다.
5. **axi_bottleneck 단독 top은 보드에 배치할 수 없다.** I/O가 222개라 ZedBoard의 200개 IOB를 넘는다(111%). 그래서 9_A의 배선 타이밍은 OOC로 확인했다. 지혜도 같은 OOC 방식이다.
6. **포트:** 9_A의 `axi_bottleneck` 외부 포트 38개는 현건 브랜치(`f340141`)의 `axi_bottleneck.v`와 이름·방향·폭이 같다. 기본 파라미터는 다르다(우리 KB 주소 폭 16, 현건 14).
