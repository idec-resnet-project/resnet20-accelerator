# R8.2 ZedBoard 100 MHz 구현 기록

Vivado 2025.1, `xc7z020clg484-1`, 주기 10.000 ns예요. [동결 RTL 해시](rtl.sha256)를 확인한 뒤 현재 소스로 새 합성·배선을 했어요. 이전 판에서 재사용한 것은 PS7·DMA·SmartConnect 등 보드 IP 생성 소스뿐이에요. 예전 가속기 합성 체크포인트나 bitstream을 결과로 쓰지 않았어요.

| 배선 후 | 가속기 단독(OOC) | ZedBoard PS·DMA 통합 |
|---|---:|---:|
| setup WNS | +0.963 ns | +0.889 ns |
| hold WHS | +0.069 ns | +0.013 ns |
| TNS / THS | 0 / 0 | 0 / 0 |
| 배선 완료 / 대상 | 3,120 / 3,120 | 11,899 / 11,899 |
| 배선 오류 / 내부 미제약 끝점 | 0 / 0 | 0 / 0 |
| Slice LUT / Slice Register | 1,700 / 1,793 | 6,064 / 7,855 |
| Block RAM Tile / DSP | 56.5 / 1 | 59.5 / 1 |

- [OOC 결과](ooc/gate.txt): 외부 AXI 입력 157개와 출력 59개에는 I/O delay 예산을 넣지 않았어요. 보드 커넥터 지연을 검증한 값이 아니에요.
- [통합 결과](ps/gate.txt) · [setup](ps/setup.rpt) · [hold](ps/hold.rpt) · [DRC](ps/drc.rpt): 일반 Warning 2건(DPOP-2, RTSTAT-10), Advisory 4건(REQP-165 2건, REQP-181 2건)이 남았어요. ‘경고 0’이라는 결과는 아니에요.
- [패키지 검증](ps/package-audit.txt) · [최종 인계 기록](HANDOFF.txt): XSA의 임베디드 bit와 [배포 bit](../../hw/implemented-r82/R8_2-ZedBoard-100MHz.bit)의 SHA-256이 같아요. [XSA](../../hw/implemented-r82/R8_2-ZedBoard-100MHz.xsa) 안의 PS·DMA·가속기·연결·리셋도 확인했어요.
- 위 결과는 Vivado의 정적 타이밍 검사예요. 실제 보드의 주파수 한계, DDR 동작, 전력이나 추론 시간은 측정하지 않았어요.

## 같은 소스로 다시 빌드하기

Windows PowerShell 7과 Vivado 2025.1이 필요해요. `reproduce/`의 내용만 짧은 새 폴더에 복사한 다음, 그 폴더에서 아래처럼 실행해요. 시드에는 보드용 생성 소스 471개만 있고 DCP·bit·XSA·가속기 RTL은 없어요. 원본 프로젝트 경로는 직접 지정해요. 몇 분이 걸리며 이미 실행 결과가 든 폴더는 덮어쓰지 않아요.

```powershell
Expand-Archive vendor-board-seed.zip -DestinationPath .
pwsh -File snapshot-launch.ps1 -ParentReady -Source 'C:\work\SingleMAC-R8_2-hoseop-acc48' -ControllerSHA 223D7D4BF7A148CE09726EA1250479D14154106F5173F3705A8D56F4043DF3FA
```

[실행 요약](SUMMARY.md) · [시드 출처](seed-origin.txt) · [서명 대상 파일 해시](signoff.sha256). 원본 장비의 절대 경로는 빌드 증거로 남겨 두었어요.
