param(
    [ValidateSet('full')][string]$Case='full',
    [string]$WorkDir=(Join-Path $env:TEMP ('r82-resnet-'+[guid]::NewGuid()))
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot/..").Path.Replace('\','/')
# R8.2는 CIFAR-10 ResNet-20의 실제 AXI 명령을 구동한다.
$top='tb_axi_bottleneck'
$bench="$root/tb/$top"; $lib="$root/tb/libs"
$model='resnet20'
$modelDir="$lib/models/$model"
# A fresh work directory prevents stale PASS markers or simulator libraries.
# 이전 실행의 uvm_test_passed 파일을 새 결과로 오인하지 않도록 작업 폴더가 비어 있을 때만 시작한다.
if(Test-Path $WorkDir){if(Get-ChildItem -Force $WorkDir){throw "WorkDir must be empty: $WorkDir"}}else{New-Item -ItemType Directory $WorkDir | Out-Null}
Push-Location $WorkDir
try {
    Write-Host "XSim $Case scratch: $((Get-Location).Path)"
    $sources=@("$lib/interfaces/axi_lite_if.sv","$lib/interfaces/axis_if.sv","$lib/model_contract_pkg.sv","$modelDir/model_pkg.sv","$lib/uvm/tb_axi_bottleneck_pkg.sv")
    # RTL은 현재 폴더에서 검색하지 않고 profile.f에 적힌 순서대로 저장소 루트 기준 경로를 만든다.
    $sources+=@(Get-Content "$root/rtl/profile.f" | Where-Object { $_.Trim() } | ForEach-Object { "$root/$($_.Trim())" })
    $sources+="$bench/$top.sv"
    $sources | ForEach-Object { if(!(Test-Path -LiteralPath $_)){throw "Missing source: $_"}; 'sv work "'+$_+'"' } | Set-Content -Encoding ascii sources.prj
    & xvlog.bat -prj sources.prj -i $lib -i $modelDir -L uvm -log compile.log
    if($LASTEXITCODE){throw 'xvlog failed'}
    & xsc.bat "$lib/C/timer.c"
    if($LASTEXITCODE){throw 'DPI timer compilation failed'}
    $dpi=@('-sv_lib','dpi')
    & xelab.bat "work.$top" -L uvm @dpi -s bench -timescale 1ns/1ps -log elaborate.log
    if($LASTEXITCODE){throw 'xelab failed'}
    # XSim's Tcl launcher splits absolute plusargs at spaces. Use the original model layout in scratch.
    # 공백이 있는 절대 경로가 XSim에서 나뉘지 않도록 모델 트리를 작업 폴더에 복사하고 TB_DIR은 상대 경로로 준다.
    New-Item -ItemType Directory -Force "inputs/$top","inputs/libs/models/$model" | Out-Null
    Copy-Item -LiteralPath "$modelDir/data" -Destination "inputs/libs/models/$model" -Recurse
    "-testplusarg TB_DIR=inputs/$top" | Set-Content -Encoding ascii simulate.f
    & xsim.bat bench -f simulate.f -runall -log simulate.log
    # 종료 코드와 UVM 통과 파일을 모두 본다. 이어서 로그에 성능 요약이 있고 실패 메시지가 없는지도 확인한다.
    if($LASTEXITCODE -or !(Test-Path uvm_test_passed)){throw 'Simulation did not pass; see simulate.log'}
    $log=Get-Content simulate.log
    if(!($log -match '^\[PERF\]') -or ($log -match '^\[ (ERROR|FATAL|FAIL) \]')){throw 'Missing PERF summary or scoreboard failure'}
    # 마지막 TLAST 이후의 준비 구간도 관측해야 통과한다. 이 구간은 추론 cycle에 포함하지 않는다.
    # ready_cycles는 양수이고 extra_words=0인 줄이 정확히 하나여야 한다. 이 정규식이 8클럭 자체를 강제하지는 않는다.
    if(@($log -match '^\[PERF_DRAIN\] ready_cycles=[1-9]\d* extra_words=0$').Count -ne 1){throw 'Missing clean final output drain'}
    # 인덱스 숫자로 다시 정렬하지 않고 로그에 찍힌 순서대로 signed raw 값을 이은 뒤 정수 기준 파일과 비교한다.
    $actual=@(foreach($line in $log){if($line -match '^\[PERF_LOGIT\] index=\d+ raw=(-?\d+)'){$Matches[1]}}) -join ' '
    $expected=(Get-Content "$modelDir/data/reference_r6_q510.txt" -Raw).Trim()
    if($actual -ne $expected){throw "R6 exact mismatch: observed '$actual', expected '$expected'"}
    Write-Output "[R6_EXACT] PASS raw=$actual"
    # 선택한 AXI 시뮬레이션의 관측 로짓과 종료 조건을 통과했다는 뜻이다. 실제 보드 지연이나 배선 후 타이밍의 PASS는 아니다.
    Write-Output "[PASS] $Case"
} finally { Pop-Location }
