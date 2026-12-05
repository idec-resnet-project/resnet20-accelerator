# R8.3 재구현 (Vivado 2025.1, PowerShell 7)

빈 짧은 경로에 이 폴더의 스크립트와 매니페스트를 복사하고 vendor-board-seed.zip을 그 경로에 풀면 seed/가 생긴다. 이전 .xpr, run, DCP, bit/XSA는 복사하지 않는다.

```powershell
Expand-Archive .\vendor-board-seed.zip .
pwsh -File .\snapshot-launch.ps1 -ParentReady -Source 'C:\work\SingleMAC-R8_3-hoseop-acc48' -ControllerSHA 09848CB6C3E75FFD63807F6A8E096C52328E1BDB4B5409CABBC99BE6A17EF4F7
```

PS+DMA와 OOC가 독립적으로 합성·배치배선된다. 현재 입력과 seed 해시를 검사하고 정상 종료 시 SUMMARY.md와 signoff.sha256을 쓴다. timing 실패 때만 같은 새 합성본으로 한 번 재시도한다. gate.tcl의 배선·DRC·타이밍 통과 조건은 R8.2와 같다.
