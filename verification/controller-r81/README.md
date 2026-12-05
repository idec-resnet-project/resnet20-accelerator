# R8.1 기능 및 에지 검증

대상은 [이 해시 목록](rtl.sha256)의 15개 활성 소스예요. 컨트롤러 SHA-256은 `B8F70E0389EFDB674D4F52690C6CAB43A2053B3030DC58A8CF740AD4647607E7`예요. 이번 변경은 컨트롤러에서 런타임 반복과 합성 전 반복 모두 없이 명령을 고르도록 만든 것이고, 코어를 다시 설계한 것은 아니에요.

## 저장한 로그

| 무엇을 확인했나 | 어느 로그를 읽나 |
|---|---|
| 독립 R8.1 AXI UVM Toy·ResNet 전체: 명령별 클럭, 정수 로짓, SNR, 마지막 전송 뒤 추가 워드 | [Toy](toy.txt) · [ResNet-20](full.txt) |
| 기준 R7과 같은 입력을 넣은 출력 33개 비교. 매 상승 에지와 1 ps 뒤에 X/Z까지 비교 | [Toy](dualtoy.txt) · [ResNet-20](dualfull.txt) · [오류·리셋·정체](directed.txt) |
| AXI 주소·쓰기 스트로브·동시 응답·출력 리셋 후 세 워드 재전송 | [fabric](fabric.txt) |
| 예전 반복식 표와 새 case 표를 0/1/X/Z 주소로 비교. 세 가지 폭, 73,728건 | [명령표 4-state](rom-equivalence.log) |
| 실측한 시뮬레이터 에지와 PS 응답 코드, 패딩, 저장, 마지막 DMA 수락 | [Toy 파형](wave/wave.log) · [오류 파형](wave/error.log) |

## 실제 Toy 추론에서 본 흐름

다음 에지 번호는 파형 관측기를 켠 이 실행에만 해당해요. 로직 지연을 읽을 때는 절대 번호보다 **무엇을 기준으로 센 E0인지**를 먼저 확인하세요.

| 관측 구간 | 직전과 직후의 차이 |
|---|---|
| CMD 수락 | n13 AXI 쓰기 수락 뒤 `cfg_enable=1`. n14에 `cfg_update`를 저장하고 DECODE로 가요. n15에는 IN_FEATURE / 응답 2예요. |
| 파라미터 수신 | n592에는 BB, n739에는 KB의 마지막 워드를 받아요. n740의 에지 후 `state_now=RUN, resp_state=4`이고 n741 에지 후에는 RUN / 0이에요. |
| 패딩 탭 | n741을 E0로 두면 E3 직후 FB 읽기값은 0xFDC0이지만 `feed_pad=1`이라 코어 입력은 0이에요. 코어는 E4에서 0을 샘플해요. |
| 일반 합성곱의 마지막 탭 | 별도 E0=n2468에서 RUN → DRAIN. E35 직후 `out_enable=1`. E36에는 FB1[63]을 쓰고 저장 수가 63→64, E37에는 IDLE / DONE이에요. 잔차·GAP에 이 클럭 수를 그대로 쓰지 마세요. |
| 최종 로짓 | n5252~5253에는 valid/ready/last=1/0/1, index=2, 데이터=0x01FA를 유지해요. n5254 직전에 1/1/1이라 그 에지에 수락하고 직후 IDLE / DONE, `output_end=1`이에요. n5255에는 펄스가 0으로 돌아가요. |
| 오류 | 명령 불일치: DECODE/0 → ERROR/8 → IDLE/0. 이른 feature TLAST: IN_FEATURE/2 → ERROR/A → IDLE/0. ERROR는 정상 완료 신호가 아니에요. |

## 재현과 한계

Vivado 2025.1 명령 창에서 루트를 기준으로 `scripts/behav_sim.bat tb_axi_bottleneck`를 실행하면 전체 단독 추론을 검사해요. 두 컨트롤러 출력 대조는 `pwsh -File verification/controller-r8/compare/run.ps1 -Mode final -Case all`로 재현해요. `compare/controller-r7.sv.ref`는 비교용 기준 파일로, 실제 합성 목록에는 없어요. [배치·배선 결과](../../docs/physical-r81/README.md)는 이 기능 시뮬레이션과 별개의 증거예요. 모든 가능한 입력에 대한 형식적 증명이나 실보드 실측은 아니에요.
