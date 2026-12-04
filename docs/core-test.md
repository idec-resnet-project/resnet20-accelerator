# `tb_core`: R6 48비트 코어에서 실행한 결과

브랜치 `feat/memory-hyunkeon-1.0.0`의 `tb/tb_core`는 코어에 직접 입력을 보내 전체 ResNet-20의 레이어별 출력 수와 사이클, 최종 로짓 SNR을 확인한다. R7에서는 이 TB의 주소 계산·전송 순서·스코어보드를 유지하고, DUT만 R6의 실제 `rtl/core/core.sv`로 연결했다. 같은 TB에서 짧은 Toy와 전체 ResNet-20을 선택할 수 있다.

| 입력 | valid 사이 idle | 모델 구간 클록 | 고정 Q5.10 로짓 일치 | float 기준 SNR |
|---|---:|---:|---:|---:|
| Toy | 0 | 4,464 | 3/3 | 65.20 dB |
| Toy | 2 | 13,064 | 3/3 | 65.20 dB |
| ResNet-20 전체 | 0 | 40,900,102 | 10/10 | 54.12 dB |

모델 구간은 reset과 선행 산술 시험을 제외하고 레이어 설정, 입력 대기와 파이프라인 비우기를 포함한다. `[ FLOW ]`는 레이어의 출력 수·순서를 검사한 결과이지, 중간 텐서의 모든 값을 독립 기준값과 비교했다는 뜻은 아니다. 이 수치는 AXI/DMA를 포함한 지연이나 보드 실측 성능이 아니다.

## 재현

Windows x64와 MSVC C++ Build Tools가 필요하다. R7에 포함된 Verilator wheel을 임시 폴더에 풀어 실행하며 R6 폴더에는 접근하지 않는다. R7 루트에서:

```powershell
.\scripts\run-core.ps1 -NegativeControl       # Toy, 전체 ResNet-20, 오답 검출
.\scripts\run-core.ps1 -Models toy -InputGap 2
```

실행 로그: [`verification/core/results`](../verification/core/results). 정상 판정에는 시뮬레이터 종료 코드 0, 모델별 exact 검사, 마지막 PASS 표시가 모두 필요하다. 오답 시험에서는 Toy의 임시 가중치 사본에서 마지막 FC의 클래스 0 bias를 1 LSB 올렸다. 출력은 `752 → 753`으로 틀렸지만 SNR은 **59.52 dB**로 브랜치 기준인 50 dB를 넘었다. 추가한 exact 검사가 클래스 0에서 종료 코드 1을 냈고 최종 PASS는 나오지 않았다.

## 원본과 달라진 부분

- 브랜치는 마지막 tap에서 별도 `residual_data` 포트로 shortcut을 보낸다. R6는 마지막 tap 다음 **유효 입력 슬롯**의 `in_data`에서 받는다. 드라이버, 대기 한도와 산술 시험을 이 규칙에 맞췄고, 실제 MAC→후처리 경로의 폭이 48비트인지 검사한다. 빌드 시 `rtl/profile.f`의 15개 RTL과 TB top 외의 설계 소스가 로드되면 실패한다. 브랜치 `tb/libs/rtl`이나 `verification/core/reference_rtl`은 DUT가 아니다.
- ResNet-20은 브랜치의 `tb/libs/models/resnet20/data/layers.txt` 30개 명령과 가중치 543,380바이트를 전부 쓴다. Toy는 브랜치 `models/toy/model_program.svh`의 5개 명령을 같은 manifest 형식으로 옮겼으며 가중치 582바이트를 쓴다. 두 모델 모두 브랜치의 입력·가중치·float 기준 파일과 R6 `verification/functional/fixtures/<모델>`의 대응 파일이 SHA-256 기준으로 같았다.
- exact 기준은 R6에 보존돼 있던 `verification/functional/fixtures/{toy,resnet20}/r2.txt`를 그대로 복사했다. 이번 실행의 DUT 출력에서 만든 값이 아니다. 원본 ZIP 식별자는 [업데이트 절차](업데이트.md), 15개 RTL의 출처는 [`rtl-sources.csv`](rtl-sources.csv)에 있다. 구형 Q7.8 예제나 post-synthesis 시뮬레이션은 이번 결과에 포함하지 않았다.
