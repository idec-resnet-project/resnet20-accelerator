param([string]$VivadoBin=$(if($env:XILINX_VIVADO){"$env:XILINX_VIVADO/bin"}elseif(Get-Command xvlog.bat -ErrorAction SilentlyContinue){Split-Path (Get-Command xvlog.bat).Source}else{'C:/Xilinx/2025.1/Vivado/bin'}))
$ErrorActionPreference='Stop'
# 작업 중인 폴더가 아니라 스크립트 위치에서 저장소 루트를 찾는다. 빌드와 로그는 실행별 하위 폴더에 둔다.
$root=(Resolve-Path "$PSScriptRoot/..").Path
$out=Join-Path $root ('.log/acc48/'+[guid]::NewGuid().ToString('N').Substring(0,8)); New-Item -Type Directory $out -Force|Out-Null
# 전체 가속기 대신 profile.f에서 MAC 어댑터와 _lhs 파일만 고른다. 이 시험으로 AXI나 모델 추론까지 검증되지는 않는다.
$rtl=@(Get-Content "$root/rtl/profile.f" | Where-Object {$_ -match '(?:_lhs|mac_accumulate)\.v$'} | ForEach-Object {Join-Path $root $_})
Push-Location $out
try {
 & "$VivadoBin/xvlog.bat" -sv @rtl "$root/verification/acc48/edge_tb.sv" "$root/verification/acc48/long_window_tb.sv"; if($LASTEXITCODE){throw 'xvlog'}
 foreach($top in 'edge_tb','long_window_tb'){
  & "$VivadoBin/xelab.bat" -timescale 1ns/1ps $top -s $top; if($LASTEXITCODE){throw "xelab $top"}
  & "$VivadoBin/xsim.bat" $top -runall -log "$top.log"; if($LASTEXITCODE){throw "xsim $top"}
  # edge_tb는 불일치가 있어도 정상 종료할 수 있다. 짧은 시험은 오답 0건, 긴 시험은 폭·창·탭·빈 클럭 수까지 로그 한 줄로 대조한다.
  $expect=if($top -eq 'edge_tb'){'^SUMMARY cases=9 mismatches=0$'}else{'^PASS: width=48 output=16 windows=7 taps=196609 bubbles=198$'}
  if(!(Select-String "$top.log" -Quiet -Pattern $expect)){throw "$top scoreboard: $out"}
 }
} finally {Pop-Location}
