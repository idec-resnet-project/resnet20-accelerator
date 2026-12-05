# R8.2 검증: 순번표가 없어도 올바른가?

아래 표는 신호 배치를 정리하기 전의 결과예요. 정리한 RTL로 다시 돌린 시험과 현재 컨트롤러 해시는 [재배치 후 회귀 로그](evidence/rtl-layout.log)에 있어요.

기존 검증에 사용한 컨트롤러 SHA-256은 `223D7D4BF7A148CE09726EA1250479D14154106F5173F3705A8D56F4043DF3FA`예요. R8.1과 외부 45개 포트의 이름·폭·순서는 같아요. 두 버전의 모든 입력에 대한 동등성 증명은 아니에요. R8.2는 일부 입력에서 의도적으로 다르게 동작해요.

| 시험 | 확인한 것 | 근거 |
|---|---|---|
| AXI UVM 전체 ResNet-20 | 실제 30개 명령, 41,389,434클럭, 정수 로짓 10/10, 부동소수점 대비 54.12 dB. 마지막 TLAST 뒤 8클럭 READY, 추가 워드 0 | [요약](evidence/xsim-axi-summary.log) · [XSim 원문](evidence/xsim-full.log) |
| 실제 CIFAR-10 이미지 10장 | Verilator로 현재 활성 RTL을 다시 컴파일했어요. 한 번만 리셋하고 연속 추론해 정수 로짓 100/100, 선택한 10장 모두 정답이에요. UVM과 호스트의 버스 스케줄이 달라 클럭 수는 다를 수 있어요. | [결과](evidence/cifar-10-checked.log) · [입력·재현](cifar/README.md) |
| 순번이 다른 실제 연산 | R8.1 INPUT→stem→SKIP→CONV와 R8.2 INPUT→stem→CONV의 FB 쓰기 32,768건에서 뱅크·주소·데이터가 전부 같아요. 강제 신호 없이 실제 MAC·BRAM을 사용했어요. 실패한 투영은 옛 RB에 손대지 않았고, 잔차 연산에서 16,384워드를 다시 읽었어요. | [A/B 로그](evidence/prefix.log) · [시험 소스](ab/prefix.sv) |
| ZedBoard fabric | 라우팅·쓰기 스트로브·동시 B/AR, 리셋 재시작을 확인했어요. 통제한 Q5.10 bias와 중앙 탭 가중치로 동일 CONV를 두 번 보내 FB 전체 16,384워드가 1.0, 그다음 0.5인지 봤어요. 추론 중 RUN·데이터를 강제하지 않았어요. | [XSim 로그](evidence/fabric-xsim.log) |
| 명령·형상·오류 | 30행의 feature/kernel/bias/result 수락은 3072/270896/794/10. 투영이 주 FB를 유지하는지, 잔차 재사용과 잘못된 FC를 거부하는지, DMA 조기·누락 TLAST와 reset을 확인했어요. 이 검사에서는 연산 제어만 분리하기 위해 일부 RUN 끝을 강제하고 코어 출력 valid를 모사했어요. | [R8.2](evidence/candidate.log) · [R8.1](evidence/oracle.log) |
| 용량·명령 경계 | 제어기 단독 시험에서 정식 30개, 거부 21개, 불완전 INPUT 1개, 작은 메모리 파라미터의 용량 초과 2개를 확인했어요. | [결과](evidence/shape-capacity.log) · [벤치](shape-capacity_tb.sv) |
| ARM 펌웨어 | ResNet만 보내는 ELF를 빌드했어요. 호스트 단위시험에서 30개 명령, DMA 549,544바이트와 12종 오류 주입을 확인했어요. 실제 보드 실행이 아니에요. | [호스트 로그](evidence/firmware-host.log) · [빌드 보고서](evidence/firmware-report.md) |

## 다시 실행하기

Vivado 2025.1의 명령 환경에서 프로젝트 루트를 기준으로 실행하세요.

```powershell
scripts\behav_sim.bat tb_axi_bottleneck
pwsh -File fpga/zedboard/test.ps1
pwsh -File verification/resnet-r82/cifar/build.ps1
pwsh -File verification/resnet-r82/cifar/test.ps1
```

A/B 벤치는 R8.1 원본이 현재 프로젝트와 나란히 있으면 기본 경로로 실행돼요. 다르게 배치했다면 각 명령에 `-Ref <R8.1 루트>`를 붙이세요. 아래 `run.ps1` 두 번은 제어기 시험이고, `prefix.ps1`은 실제 코어·메모리 비교예요.

```powershell
pwsh -File verification/resnet-r82/ab/run.ps1 -Oracle
pwsh -File verification/resnet-r82/ab/run.ps1
pwsh -File verification/resnet-r82/ab/prefix.ps1
```

AXI UVM의 clock_ns=20은 테스트벤치 클럭이에요. ZedBoard의 100 MHz 통과는 별도의 [배치·배선 보고서](../../docs/physical-r82/README.md)로 확인해요.
