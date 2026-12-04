# R7 물리 구현 검증

이 기록은 `rtl/profile.f`의 15개 RTL로 새로 실행한 Vivado 2025.1 구현과 배포 파일을 구분한다. 보드에 연결하거나 SD 부팅, UART 출력, 소비전력을 실측하지 않았다.

현재 `hw/prebuilt/`에는 이 R7 RTL로 생성한 bitstream과 XSA, 새 XSA에서 빌드한 FSBL, ARM 추론 앱, BOOT.BIN을 넣었다. XSA 안의 bitstream과 배포 bitstream이 일치하고, 부트 이미지의 세 파티션이 각각의 입력 파일과 일치한다. BOOT.BIN SHA-256: `0835C69826B40CD97756502D8D09D8ED4C17CAE13C838EA3D2E253A11D15ECA7`. [부팅 파일 대조 기록](boot.txt)

## 최종 결과

| 100 MHz | WNS / WHS | LUT / FF | BRAM 타일 / DSP | 온칩 전력 추정 |
|---|---|---|---|---|
| [가속기 OOC](ooc.txt) | +0.630 / +0.099 ns | 1,634 / 1,699 | 56.5 / 1 | 0.250 W |
| [PS + DMA 보드 설계](ps.txt) | +1.014 / +0.010 ns | 5,995 / 7,753 | 59.5 / 1 | 1.879 W |

보드 배선은 11,702/11,702 nets, 라우팅 오류 0건이다. OOC에는 DPOP-2·ZPS7-1 경고가, 보드에는 DPOP-2·RTSTAT-10 경고 및 write-first 관련 안내 4건이 남았다. 전력은 Vivado 추정으로 보드 입력 전력 측정값이 아니다.

## 이번 실행

- 대상: `xc7z020clg484-1`, Vivado 2025.1. 새 작업공간 두 곳에 동일한 15개 RTL을 복사해 `project.ps1 ooc -Build`와 `project.ps1 ps -Build`를 병렬 실행했다. 원래 XPR은 열거나 덮어쓰지 않았다.
- OOC는 `s_axi_aclk` 10 ns만 제약한다. 외부 핀과 입출력 지연이 없어 OOC 수치는 내부 레지스터 경로에 대한 것이다. 보드 쪽은 `sys_wrapper`의 Y9 100 MHz 입력을 기준으로 별도 확인한다.
- PS 설정: DMA `0x40400000`, 가속기 `0x60000000`, HP0 DDR 512 MiB. DDR `MT41J128M16 HA-15E`, SD0 MIO 40..45, UART1 MIO 48..49를 확인했다.
- [펌웨어 검사](firmware.txt): Toy 5개·ResNet20 30개 명령과 오류 주입 12건을 통과했다. ELF 진입점 `0x01001000`, 정렬된 DDR LOAD 데이터와 패킷 바이트 일치. 이 검사는 보드에서 추론했다는 뜻이 아니다.

## 폐기한 첫 구현

첫 OOC 배선은 100 MHz를 만족했지만 bias RAMB18의 `RSTREGB`가 비동기 리셋을 가진 플롭의 출력을 받아 `REQP-1840`이 1건 발생했다. 이 구현은 배포 후보에서 제외했다. 새 OOC·PS 흐름은 두 설계 모두 `REQP-1839/1840`이 0건이어야 통과한다.


새 OOC DRC 검사를 첫 후보의 배선 체크포인트에 다시 적용해, 실제로 같은 `REQP-1840`에서 실패하는 것까지 확인했다.

후속 후보에서는 비동기 핸드셰이크 차단과 BRAM 제어 경로의 플롭을 분리했다. [입력 RTL 15개 SHA256](rtl.sha256)은 두 작업공간에서 일치했다. 최종 구현에서 두 경로 모두 REQP-1839/1840은 0건이다.
