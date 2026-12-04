param(
    [ValidateSet('toy','full','partial','conv1x1','conv3x3','conv3x3stride','stepbystep')][string]$Case='toy',
    [string]$WorkDir=(Join-Path $env:TEMP ('r7-perf-'+[guid]::NewGuid()))
)
$ErrorActionPreference='Stop'
if ($Case -notin 'toy','full') { throw "Unsupported branch case '$Case': R6 accepts only the complete Toy or ResNet20 command schedule. See docs/perf.md." }
$root=(Resolve-Path "$PSScriptRoot/..").Path.Replace('\','/')
$top='tb_axi_bottleneck'; if($Case -ne 'full'){ $top+='_'+$Case }
$bench="$root/tb/$top"; $lib="$root/tb/libs"
$model=if($Case -eq 'full'){'resnet20'}else{'toy'}
$modelDir="$lib/models/$model"
# A fresh work directory prevents stale PASS markers or simulator libraries.
if(Test-Path $WorkDir){if(Get-ChildItem -Force $WorkDir){throw "WorkDir must be empty: $WorkDir"}}else{New-Item -ItemType Directory $WorkDir | Out-Null}
Push-Location $WorkDir
try {
    Write-Host "XSim $Case scratch: $((Get-Location).Path)"
    $sources=@("$lib/interfaces/axi_lite_if.sv","$lib/interfaces/axis_if.sv","$lib/model_contract_pkg.sv","$modelDir/model_pkg.sv","$lib/uvm/tb_axi_bottleneck_pkg.sv")
    $sources+=@(Get-Content "$root/rtl/profile.f" | Where-Object { $_.Trim() } | ForEach-Object { "$root/$($_.Trim())" })
    $sources+="$bench/$top.sv"
    $sources | ForEach-Object { if(!(Test-Path -LiteralPath $_)){throw "Missing source: $_"}; 'sv work "'+$_+'"' } | Set-Content -Encoding ascii sources.prj
    & xvlog.bat -prj sources.prj -i $lib -i $modelDir -L uvm -log compile.log
    if($LASTEXITCODE){throw 'xvlog failed'}
    $dpi=@(); if($Case -eq 'full'){
        & xsc.bat "$lib/C/timer.c"
        if($LASTEXITCODE){throw 'DPI timer compilation failed'}
        $dpi=@('-sv_lib','dpi')
    }
    & xelab.bat "work.$top" -L uvm @dpi -s bench -timescale 1ns/1ps -log elaborate.log
    if($LASTEXITCODE){throw 'xelab failed'}
    # XSim's Tcl launcher splits absolute plusargs at spaces. Use the original model layout in scratch.
    New-Item -ItemType Directory -Force "inputs/$top","inputs/libs/models/$model" | Out-Null
    Copy-Item -LiteralPath "$modelDir/data" -Destination "inputs/libs/models/$model" -Recurse
    "-testplusarg TB_DIR=inputs/$top" | Set-Content -Encoding ascii simulate.f
    & xsim.bat bench -f simulate.f -runall -log simulate.log
    if($LASTEXITCODE -or !(Test-Path uvm_test_passed)){throw 'Simulation did not pass; see simulate.log'}
    $log=Get-Content simulate.log
    if(!($log -match '^\[PERF\]') -or ($log -match '^\[ (ERROR|FATAL|FAIL) \]')){throw 'Missing PERF summary or scoreboard failure'}
    # 마지막 TLAST 이후의 준비 구간도 관측해야 통과한다. 이 구간은 추론 cycle에 포함하지 않는다.
    if(@($log -match '^\[PERF_DRAIN\] ready_cycles=[1-9]\d* extra_words=0$').Count -ne 1){throw 'Missing clean final output drain'}
    $actual=@(foreach($line in $log){if($line -match '^\[PERF_LOGIT\] index=\d+ raw=(-?\d+)'){$Matches[1]}}) -join ' '
    $expected=(Get-Content "$modelDir/data/reference_r6_q510.txt" -Raw).Trim()
    if($actual -ne $expected){throw "R6 exact mismatch: observed '$actual', expected '$expected'"}
    Write-Output "[R6_EXACT] PASS raw=$actual"
    Write-Output "[PASS] $Case"
} finally { Pop-Location }
