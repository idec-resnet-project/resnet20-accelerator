# AXI 성능·정합성 검증 (Vivado XSim 2025.1)

저장소 루트에서 실행한다. Windows PATH에 Vivado 2025.1의 `bin`이 있어야 한다. 별도 모델 생성이나 Python 설치는 필요 없다.

```powershell
.\scripts\run-perf.ps1 -Case toy
.\scripts\run-perf.ps1 -Case full
```

기본 작업 폴더는 실행마다 새로 만든 `%TEMP%\r7-perf-<GUID>`다. 같은 위치에서 재현하려면 비어 있는 `-WorkDir`를 지정한다. 컴파일 목록은 `sources.prj`, 전체 결과는 `simulate.log`에 남는다. `[PASS] toy` 또는 `[PASS] full`이 최종 판정이다. XSim이 정상 종료해도 `uvm_test_passed`와 추가 전송 0개인 `[PERF_DRAIN]` 기록이 모두 있어야 통과한다. 마지막으로 R6 원시 출력과 워드 단위로 비교한다.

## 무엇을 비교하는가

다운로드 브랜치의 AXI-Lite/AXIS UVM agent, 명령 시퀀스, 프레이밍·데이터·SNR scoreboard, 모델 명령표와 입력·가중치·float 기준값을 사용한다. DUT 소스는 `rtl/profile.f`의 15개뿐이다. dummy, 연산 대체용 C 모델, reference RTL은 컴파일하지 않는다. Full에서만 브랜치의 Windows DPI 타이머를 사용해 호스트 경과 시간과 watchdog 진행률을 표시한다. 진행률은 추론 시간이 아니다.

R6에 맞춘 변경은 입력 스트림의 배열 순서다. HWC fixture를 CHW로 바꾸는 브랜치의 전처리를 Toy/Full AXI 입력에서 제외했다. DUT는 HWC 순서로 저장한다. 나머지 fixture와 50 dB SNR 기준은 그대로다. 별도로 `reference_r6_q510.txt`에 R6의 `results/functional/r6/{toy,resnet20}.log` 중 `raw=` 행을 보관해 부호 있는 Q5.10 출력을 정수 단위로 비교한다.

`[PERF_CMD]`는 한 명령의 UVM 실행 시작부터 전송·상태 확인·scoreboard 검사 종료까지, `[PERF]`는 전체 명령열의 경과 cycle을 기록한다. 리셋은 제외한다. 네 카운트는 monitor가 실제로 관측한 feature/kernel/bias/output handshake 횟수다. output stall은 TVALID=1, TREADY=0인 클록 수다. Toy TB 주기는 2 ns, Full은 20 ns다. 100 MHz 환산은 cycle×10 ns이며 보드 실측이나 타이밍 클로저 결과가 아니다.

최종 명령의 상태 확인과 예상 출력 수신이 모두 끝나면 `[PERF]`를 기록한다. 그 뒤 결과 포트의 TREADY를 8클록 연속으로 올린다. 이때 TVALID가 1이면 이미 N개가 정확히 나왔더라도 추가 워드로 세고, X/Z여도 실패한다. `[PERF_DRAIN]`의 `extra_words`는 이 8클록의 전송 수다. 본 측정의 cycle·stall·포트별 전송 수에는 합산하지 않는다. 8클록 뒤에 처음 나타나는 출력까지 보장하는 검사는 아니다.

| 테스트 | R6 replay cycles | R7 UVM cycles | R6 → R7 output stall | SNR | R6 raw 일치 |
|---|---:|---:|---:|---:|---|
| Toy | 4,965 | 5,246 | 6 → 26 | 65.20 dB | 3/3 |
| ResNet20 전체 | 41,248,174 | 41,389,432 | 20 → 6 | 54.12 dB | 10/10 |

100 MHz 환산 지연은 Toy 52.46 µs, ResNet20 413.89432 ms다. R6 replay와 R7 UVM의 전송 간격, 출력 backpressure, 상태 폴링 간격이 다르므로 cycle 차이를 RTL 속도 변화로 해석하지 않는다. 최종 RTL에서 Toy와 ResNet20 모두 8클록 동안 추가 출력이 없었다. 명령별 측정치와 실행한 RTL의 해시는 [Toy 로그](perf-toy.txt)와 [Full 로그](perf-full.txt)에 있다.

## 실패 검출과 지원 범위

Toy float 기준값의 첫 줄만 8.0으로 바꾼 임시 복제본에서 DUT 출력은 그대로지만 SNR이 0.87 dB로 떨어졌다. scoreboard가 통과 마커를 만들지 않았고 실행기는 exit 1을 반환했다. 별도의 실행에서 float 기준값을 복구하고 R6 정수 기준값만 752에서 753으로 바꾸자 SNR은 다시 통과했지만 워드 비교에서 exit 1로 실패했다. 원본 fixture는 변경하지 않았다.

추가 출력은 기준값을 고치지 않고 시험했다. 임시 Toy RTL의 결과 포트에서 세 번째 워드의 TLAST가 수락되면 `16'h4bad` 한 워드를 붙이고, TREADY를 받을 때까지 TVALID·TDATA·TKEEP·TLAST를 유지했다. 첫 세 정수는 `752 -573 506`, SNR은 65.20 dB로 정상이다. 하지만 `[PERF_DRAIN]`에서 네 번째 전송(`extra_words=1`)이 잡혀 `[EXTRA_BEAT]` 오류가 났다. 통과 마커는 없었고 실행기는 exit 1을 반환했다. 같은 RTL에서 drain 호출과 실행기 drain 조건만 뺀 임시 복제본은 R6 정수 비교까지 통과했다(exit 0). [세 대조 시험 로그](perf-negative.txt)

브랜치의 partial, conv1x1, conv3x3, conv3x3stride, stepbystep 모델과 top은 비교용으로 보관한다. R6 controller는 Toy/ResNet20 INPUT과 이어지는 고정 명령열만 허용한다. partial/conv3x3/stride는 첫 INPUT이 맞지 않고, conv1x1/stepbystep 첫 단계는 Toy INPUT 후 독립 CONV OUT을 보내므로 다음 명령이 맞지 않는다. 실제 XSim 진단은 [미지원 케이스 로그](perf-unsupported.txt)에 있다. 실행기는 이 다섯 이름에 대해 컴파일 전에 중단한다. 이들을 통과시키기 위해 DUT나 검증값을 바꾸지 않았다.
