# SingleMAC R9_B: 레이어 순번 없이 ResNet-20 실행하기

**Vivado 프로젝트:** [PS+DMA](Vivado/ps/ps.xpr) · [가속기 OOC](Vivado/ooc/ooc.xpr) · [더블클릭으로 보드 프로젝트 열기](Open_Vivado.cmd)

**결과:** [result/README.md](result/README.md) · **도감:** [SingleMAC-R9_B-Atlas.html](docs/SingleMAC-R9_B-Atlas.html) · [컨트롤러 RTL](rtl/compute/controller.sv)

R9_B는 R8.3의 PS+DMA 통합 구조를 그대로 둔 판이에요. 이 폴더의 Vivado 프로젝트에서 합성·구현·bitstream을 새로 만들었고, TB의 DUT 파라미터를 보드 빌드 값(FB 14)에 맞췄어요. 팀 기준 top으로 잰 결과는 R9_A에 있어요.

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

- **전체 ResNet:** Vivado 2025.1 명령 환경에서 `scripts\behav_sim.bat tb_axi_bottleneck`. [R8.3 추론 로그](docs/physical-r83/xsim-summary.log) · [R8.2의 기능·오류 시험](verification/resnet-r82/README.md).
- **펌웨어:** [ZedBoard 실행 안내](hw/README.md). R8.2 기본 앱은 Toy 선행 실행 없이 ResNet만 보내요. 배포된 BOOT.BIN/ELF는 R8.2 기록이에요.
- **물리 구현(R8.3):** 같은 HDL로 새로 합성·구현한 [보고서](docs/physical-r83/README.md)와 `hw/implemented-r83/R8_3-ZedBoard-100MHz.{bit,xsa}`가 현재 기준이에요.
- **물리 구현(R8.2 기록):** [R8.2 100 MHz 결과](docs/physical-r82/README.md). 신호 재배치 전 RTL로 만든 bit/XSA는 `hw/implemented-r82/`에 있어요. `hw/prebuilt/`의 R7 이미지는 R8.2가 아니에요.
- **이전 결과:** [R8.1 도감](docs/archive/design_atlas_R8.1.html)과 [R7 문서](README-R7.md)는 당시 버전의 기록이에요. R8.2부터 Toy 벤치, 과거의 R7↔R8.1 lockstep, Cora 보드 시험은 실행 경로가 아니에요.

컨트롤러는 진혁 R2 계열이고 MAC은 호섭의 ACC48 경로를 그대로 써요. R8.3의 HDL은 R8.2와 같아요. 신호 배치를 제외하고 R8.1 대비 R8.2에서 동작이 바뀐 활성 합성 RTL은 `rtl/compute/controller.sv` 하나예요. R8.3용 SD 부팅 이미지는 새로 만들지 않았고, ZedBoard 실물 부팅·DDR·DMA·전력은 미측정이에요.
