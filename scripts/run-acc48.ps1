param([string]$VivadoBin=$(if($env:XILINX_VIVADO){"$env:XILINX_VIVADO/bin"}elseif(Get-Command xvlog.bat -ErrorAction SilentlyContinue){Split-Path (Get-Command xvlog.bat).Source}else{'C:/Xilinx/2025.1/Vivado/bin'}))
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot/..").Path
$out=Join-Path $root ('.log/acc48/'+[guid]::NewGuid().ToString('N').Substring(0,8)); New-Item -Type Directory $out -Force|Out-Null
$rtl=@(Get-Content "$root/rtl/profile.f" | Where-Object {$_ -match '(?:_lhs|mac_accumulate)\.v$'} | ForEach-Object {Join-Path $root $_})
Push-Location $out
try {
 & "$VivadoBin/xvlog.bat" -sv @rtl "$root/verification/acc48/edge_tb.sv" "$root/verification/acc48/long_window_tb.sv"; if($LASTEXITCODE){throw 'xvlog'}
 foreach($top in 'edge_tb','long_window_tb'){
  & "$VivadoBin/xelab.bat" -timescale 1ns/1ps $top -s $top; if($LASTEXITCODE){throw "xelab $top"}
  & "$VivadoBin/xsim.bat" $top -runall -log "$top.log"; if($LASTEXITCODE){throw "xsim $top"}
  $expect=if($top -eq 'edge_tb'){'^SUMMARY cases=9 mismatches=0$'}else{'^PASS: width=48 output=16 windows=7 taps=196609 bubbles=198$'}
  if(!(Select-String "$top.log" -Quiet -Pattern $expect)){throw "$top scoreboard: $out"}
 }
} finally {Pop-Location}
