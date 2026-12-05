# SingleMAC R7 · 호섭 MAC 48비트

현건 1.0.0 브랜치의 성능 테스트벤치로 **R6의 가속기**를 시험하는 버전이다. 진혁 컨트롤러, 호섭 MAC의 48비트 누산, 16비트 Q5.10 출력은 그대로다. R6의 연산부는 유지하고 AXI 명령·상태 읽기와 출력 스트림의 리셋 처리를 수정했다. UVM은 마지막 출력 이후의 여분 전송도 확인한다. `docs/rtl-sources.csv`에서 `r6_sha256`은 원본, `r7_sha256`은 현재 배포본의 해시다.

## 실행

Windows에서 Vivado 2025.1의 명령 창을 열고 이 폴더로 이동한다. 일반 PowerShell이라면 Vivado의 `bin`을 PATH에 추가한다. 코어 시험은 MSVC x64 빌드 도구와 동봉한 Verilator를 사용한다.

~~~bat
scripts\behav_sim.bat tb_axi_bottleneck_toy
scripts\behav_sim.bat tb_axi_bottleneck
scripts\behav_sim.bat tb_core
~~~

첫 줄은 AXI로 Toy 명령 5개를, 둘째 줄은 ResNet-20 전체 명령 30개를 넣는다. 셋째 줄은 AXI와 컨트롤러를 우회해 실제 연산 코어를 직접 구동한다. 과거 예제에서 쓰던 참조 코어와 dummy는 가속기 파일 목록에 없다. 자세한 조건과 출력은 아래 시험별 기록을 본다.

## 수정한 동작과 확인 방법

- **명령을 쓰자마자 상태를 읽을 때:** 이전 명령이 완료된 상태에서 다음 명령의 쓰기 응답(B)과 상태 읽기 주소(AR)가 같은 클록에 수락될 수 있다. 이때 이전 `DONE`을 새 명령의 완료로 돌려주지 않는다.
- **결과 전송 도중 리셋할 때:** 외부 리셋이 들어오면 출력 `TVALID`를 내리고, 내부 리셋을 클록에 맞춰 해제한 뒤에만 새 전송을 허용한다. BRAM 제어 레지스터의 동기 리셋은 유지했다. 두 조건은 `pwsh -File fpga/zedboard/test.ps1`로 재현할 수 있다. [수정 전후 로그](docs/axi-review.txt)
- **마지막 로짓 뒤:** UVM이 예상 출력 개수와 `TLAST`를 확인한 뒤에도 여분의 전송이 없는지 검사한다. 이 확인 시간은 기존 성능 측정 구간에 더하지 않는다. [시험 조건과 로그](docs/perf.md)
- **모델과 브랜치를 업데이트할 때:** 보드 패킷을 만들기 전에 시험 입력과 펌웨어 입력의 일치를 확인한다. 새 브랜치 ZIP에서 파일명의 대소문자만 바뀐 경우도 변경으로 표시한다. [업데이트 절차](docs/업데이트.md)

## 어디를 수정하나

| 바꿀 대상 | 위치 |
|---|---|
| 컨트롤러·메모리·AXI / 연산 코어 | `rtl/compute/` / `rtl/core/`. 시뮬레이션과 Vivado의 활성 소스 목록은 `rtl/profile.f` 하나다. |
| 시험 시나리오 / 공통 드라이버와 입력 | `tb/tb_*/` / `tb/libs/`. 주 시험 경로는 1.0.0과 같다. |
| 시험 실행 / 독립 검증 | `scripts/` / `verification/`. 48비트 경계만 확인하려면 `scripts/run-acc48.ps1`. |
| Vivado / 보드 펌웨어 | [fpga/zedboard](fpga/zedboard/README.md) / [hw](hw/README.md). 생성한 XPR은 `fpga/zedboard/_gen/`에 둔다. |

다음 팀 릴리스는 [업데이트 방법](docs/업데이트.md)대로 원본 ZIP 간의 차이부터 확인한다. 옛 프로젝트·배선 캐시와 참조 RTL 사본을 한데 섞지 않는다. 브랜치 1.0.0의 Vitis 작업공간과 생성 IP를 넣지 않았고, 보드 부팅을 위해 필요한 R6 이미지와 빌드 입력만 보존했다.

## 확인한 결과

| 시험 구간 | Toy | ResNet-20 전체 |
|---|---:|---:|
| 코어 직접 구동, 입력 간 빈 클록 0 | 4,464클록 | 40,900,102클록 |
| AXI UVM, 명령열 시작부터 마지막 검사까지 | 5,246클록 | 41,389,432클록 |
| 두 시험의 최종 로짓 / float 기준 SNR | 3/3 일치 · 65.20 dB | 10/10 일치 · 54.12 dB |

41,389,432클록은 100 MHz로 환산하면 **413.89432 ms**다. PS 실행 시간이나 DDR·DMA를 포함한 보드 실측이 아니다. 기존 R6 재생기와 UVM은 전송 간격과 상태 확인 방식이 달라 사이클 차이가 난다. 자세한 조건과 명령별 클록은 [AXI 성능 시험](docs/perf.md), 코어 단독 측정과 오답 검출은 [코어 시험](docs/core-test.md)에 있다.

- [R6와 독립 비교한 결과](docs/r6-regression.txt): Toy·전체·좌우반전 로짓 23개 일치. 좌우반전은 별도 재생기 시험이며 브랜치 UVM 결과에는 넣지 않았다. 48비트 경계 9/9, 장기 누산 7/7 통과. 34비트 사본은 두 경계값이 달라 같은 실행기에서 실패했다.
- **지원하지 않는 명령열:** partial·conv1x1·conv3x3·conv3x3stride·stepbystep은 고정된 R6 명령 순서와 맞지 않는다. 원형을 비교용으로 남기고 실행기는 시험 전에 이유를 출력한다.
- Vivado에서 R7 OOC·PS XPR을 각각 다시 열어 소스와 제약을 확인했다. ZIP에는 생성 캐시와 XPR을 넣지 않으므로 [프로젝트 생성 명령](fpga/zedboard/README.md)을 한 번 실행한다. R7을 새로 배선한 결과 100 MHz에서 OOC는 +0.630/+0.099 ns, PS+DMA는 +1.014/+0.010 ns(WNS/WHS)다. 두 경로 모두 BRAM 비동기 제어 경고(REQP-1839/1840) 0건이다. [배선·부트 검증 기록](docs/physical-r7/README.md)
- `hw/prebuilt/BOOT.BIN`은 이번 R7 배선과 새 XSA의 FSBL로 만든 이미지다. 세 파티션을 원래 ELF·bitstream과 대조했다. 실제 보드의 SD 부팅, DMA 추론 및 전력은 측정하지 않았다.
