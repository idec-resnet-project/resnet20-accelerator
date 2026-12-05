$ErrorActionPreference='Stop'
$d=$PSScriptRoot; $root=(Resolve-Path "$d/../..").Path
# 합성에 쓰는 profile.f에서 RTL을 읽고, fabric 래퍼와 테스트벤치는 아래 컴파일에서만 별도로 더한다.
$src=Get-Content "$root/rtl/profile.f" | Where-Object {$_ -and !($_.StartsWith('#'))} | ForEach-Object {Join-Path $root $_}
New-Item -ItemType Directory -Force "$d/_gen/test" | Out-Null; Push-Location "$d/_gen/test"
# xvlog로 컴파일하고 xelab으로 fabric_tb를 구성한 뒤 xsim으로 실행한다. 보드나 PS·DMA를 구동하는 시험은 아니다.
# AXI 응답·스트림 라우팅·리셋 후 재전송 검사는 xsim 종료 코드가 0이고 로그에 PASS fabric R82:이 있어야 통과한다.
try { & xvlog.bat -sv @src "$d/fabric.v" "$d/fabric_tb.sv"; if($LASTEXITCODE){throw 'compile failed'}; & xelab.bat --timescale 1ns/1ps --mt 2 fabric_tb -s fabric_test; if($LASTEXITCODE){throw 'elaboration failed'}; & xsim.bat fabric_test -runall; if($LASTEXITCODE -or !(Select-String -Quiet -Path xsim.log -Pattern 'PASS fabric R82:')){throw 'regression failed'} } finally {Pop-Location}


