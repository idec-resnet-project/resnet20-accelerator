# SingleMAC R9_A: 레이어 순번 없이 ResNet-20 실행하기

**Vivado 프로젝트:** [팀 기준 합성 top](Vivado/top/top.xpr) · [가속기 OOC 배선](Vivado/ooc/ooc.xpr) · [더블클릭으로 열기](Open_Vivado.cmd) · [결과](result/README.md) · [설계 도감](docs/SingleMAC-R9_A-Atlas.html) · [컨트롤러 RTL](rtl/compute/controller.sv)

R9_A는 R8.3 RTL에서 PS·DMA·fabric 래퍼를 떼어 내고 팀 기준 top `axi_bottleneck`으로 합성·검증한 판이에요. 외부 포트 38개는 현건 버전과 같아요. 보드 전체 설계는 R9_B에 있어요.

PS는 **무슨 연산을 할지** 순서대로 보내고, 컨트롤러는 **현재 FB와 RB에 무엇이 들어 있는지** 기억해요. RTL에 ResNet의 30개 레이어나 Toy의 5개 레이어를 넣지 않아요. 펌웨어와 테스트벤치의 30개 명령은 가속기를 구동하는 **프로그램**이에요. 이를 RTL의 명령 허용표로 사용하지 않아요.

## 같은 명령을 두 번 보내면

예를 들어 `0x03C20A50`은 ‘3×3, padding 1, stride 1, 출력 16채널, CONV+ReLU’예요. 32×32 RGB를 받은 직후라면 한 출력에 필요한 곱은 3×3×3=27번이고, 32×32×16을 읽는다면 같은 명령으로 3×3×16=144번이에요. 가중치 전송도 432워드에서 2,304워드로 바뀌어요. PS가 다음 명령으로 SKIP을 보냈는지는 이 계산에 쓰지 않아요.

- **C0:** IDLE이 CMD를 잡아요. **C1:** opcode와 필드를 해석하고 현재 FB/RB 형상과 맞는지 확인해요. **C2:** 폭과 워드 수를 구해요. **C3:** 메모리·반복 카운터 용량을 확인하고 IN_FEATURE, IN_PARAM, RUN 또는 ERROR를 선택해요. 준비 중에는 DMA READY가 서지 않아요.
- **주 경로:** INPUT의 3,072번째 워드를 올바른 TLAST와 함께 받아야 FB가 유효해요. 보통 합성곱은 필요한 출력이 모두 저장된 뒤 다음 FB 형상을 확정해요.
- **잔차 경로:** identity는 주 FB를 RB로 복사해요. stride 2 투영은 RB만 축소하고 주 FB는 그대로 둬요. 뒤따르는 주 경로 합성곱도 원래 FB에서 출발해요. residual은 같은 형상의 유효한 RB를 요구하고, 연산이 끝나면 RB를 소비해요.
- **마지막 연산:** 8×8×64 잔차+GAP는 64개 공간 위치를 채널별로 평균해서 1×1×64를 저장해요. FC는 이를 10개 로짓으로 바꿔요. 마지막 결과를 DMA가 받아야 FC가 DONE이에요.

## 어디까지 허용하나요?

정사각형 CIFAR-10 ResNet-20에 필요한 형상과 opcode만 지원해요. RGB→16, 같은 채널의 3×3, stride 2의 16→32·32→64, 1×1 투영, 잔차 및 GAP/FC예요. 모델에서 의미 있는 연산인지까지 RTL이 판단하지는 않아요. 예를 들어 같은 크기의 CONV를 추가하거나 잔차를 복사하지 않고 일반 CONV를 한 번 더 실행할 수 있어요. 반면 RB 없이 residual을 보내거나 GAP 전에 FC를 보내면 응답은 8, 전송 길이와 TLAST가 어긋나면 A예요. Toy 호환이나 임의 크기의 범용 CNN은 목표가 아니에요.

RTL은 기능별 신호 선언, 같은 순서의 `assign`, `always`·인스턴스 순으로 읽으면 돼요. [재배치 후 회귀 결과](verification/resnet-r82/evidence/rtl-layout.log)는 기존 비트스트림의 합성·배선 기록과 구분했어요.

## 실행과 근거

- **전체 ResNet:** Vivado 2025.1 명령 환경에서 `scripts\behav_sim.bat tb_axi_bottleneck`. 결과는 [result/9_A_SNR_ResNet20.log](result/9_A_SNR_ResNet20.log)예요. [R8.2의 기능·오류 시험](verification/resnet-r82/README.md)은 같은 RTL의 이전 기록이에요.
- **합성·배선:** `pwsh -File fpga/zedboard/project.ps1 top -Build`는 팀 기준 합성과 Utilization 보고서까지, `ooc -Build`는 OOC 배선까지 실행해요. 기존 `Vivado/top`, `Vivado/ooc`가 있으면 덮어쓰지 않아요.
- **이전 결과:** `docs/physical-r8*`, [R7 문서](README-R7.md), `docs/archive/`의 도감은 PS 보드 빌드를 포함한 당시 기록이에요.

컨트롤러는 진혁 R2 계열이고 MAC은 호섭의 ACC48 경로를 그대로 써요. R9_A의 HDL은 R8.3과 같고, TB의 DUT 파라미터만 합성 기본값에 맞췄어요.
