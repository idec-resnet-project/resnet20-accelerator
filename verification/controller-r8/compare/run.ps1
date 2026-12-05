param(
 [ValidateSet('self','mutation','final')][string]$Mode='final',
 [ValidateSet('directed','toy','full','all')][string]$Case='all',
 [string]$OutDir=(Join-Path ([IO.Path]::GetTempPath()) 'r8-controller-checks'),
 [string]$R7, 
 [string]$R8=(Resolve-Path "$PSScriptRoot/../../..").Path
)
$ErrorActionPreference='Stop'
if($Mode -eq 'mutation' -and $Case -ne 'directed'){throw 'Use mutation with -Case directed.'}
$old=if($R7){Join-Path $R7 'rtl/compute/controller.sv'}else{Join-Path $PSScriptRoot 'controller-r7.sv.ref'};if(!$R7){$R7=$R8};$new=if($Mode -eq 'final'){Join-Path $R8 'rtl/compute/controller.sv'}else{$old}
$run=Join-Path $OutDir ((Get-Date -Format 'yyyyMMdd-HHmmss-fff')+"-$Mode-$Case-"+[guid]::NewGuid().ToString().Substring(0,6))
$null=New-Item -ItemType Directory -Path $run
Write-Host "QA_RUN=$run";Start-Transcript -LiteralPath "$run/runner.log" | Out-Null
try {
 & node "$PSScriptRoot/make-pair.cjs" $old $new $run $Mode
 if($LASTEXITCODE){throw 'Pair generation failed'}
 $cases=if($Case -eq 'all'){@('directed','toy','full')}else{@($Case)}
 if($cases -contains 'toy' -or $cases -contains 'full'){
   # Keep the original scoreboard/run-perf and all non-controller sources untouched.
   $stage="$run/r7-base";New-Item -ItemType Directory "$stage/scripts"|Out-Null
   Copy-Item "$R7/rtl","$R7/tb" -Destination $stage -Recurse
   $perf=Get-Content "$R7/scripts/run-perf.ps1" -Raw
   $hook='& xelab.bat "work.$top"';if(!$perf.Contains($hook)){throw 'Cannot configure QA elaboration'}
   $perf.Replace($hook,'& xelab.bat -O0 -debug all "work.$top"')|Set-Content -Encoding utf8 "$stage/scripts/run-perf.ps1"
   Copy-Item "$run/controller.sv" "$stage/rtl/compute/controller.sv" -Force
 }
 foreach($c in $cases){
   $dir="$run/$c"
   if($c -eq 'directed'){
     New-Item -ItemType Directory $dir | Out-Null;Push-Location $dir
     try {
       & xvlog.bat -sv "$run/controller.sv" "$PSScriptRoot/directed.sv" -log compile.log
       if($LASTEXITCODE){throw 'xvlog failed'}
       & xelab.bat work.directed -O0 -debug all -s bench -timescale 1ns/1ps -log elaborate.log
       if($LASTEXITCODE){throw 'xelab failed'}
       & xsim.bat bench -runall -log simulate.log
       $simExit=$LASTEXITCODE
     } finally {Pop-Location}
   } else {
     & "$stage/scripts/run-perf.ps1" -Case $c -WorkDir $dir
     $simExit=0 # original runner throws unless UVM, exact integer logits, and drain all pass
   }
   $log=Get-Content "$dir/simulate.log" -Raw
   if($Mode -eq 'mutation'){
     if($log -notmatch '(?m)^\[EQ_FAIL\]' -or $log -notmatch '(?m)^\[EQ_PORT\] cfg_response_out ref=0000 candidate=000x' -or $log -match '\[DIRECTED_PASS\]'){throw 'Known 4-state mutation not detected'}
     Write-Host '[MUTATION_CAUGHT]';continue
   }
   if($simExit -or $log -match '(?im)^\[EQ_FAIL\]|^fatal:|^error:' -or $log -notmatch '(?m)^\[EQ_COUNTS\] cycles=(\d+) post=(\d+) outputs=33 bits=(\d+)'){throw "Missing comparison or simulation failure: $dir"}
   $n=[long]$Matches[1];$post=[long]$Matches[2];$bits=[int]$Matches[3];$expectedBits=@{directed=173;toy=139;full=181}[$c];if($n -lt 2 -or $post -ne $n -or $bits -ne $expectedBits){throw "Bad comparison counts: cycles=$n post=$post bits=$bits"}
   if($c -eq 'directed' -and $log -notmatch '(?m)^\[DIRECTED_PASS\]'){throw 'Directed checks did not finish'}
   if($c -ne 'directed' -and [regex]::Matches($log,'(?m)^\[EQ_LAST\]').Count -ne 1){throw 'Expected one final result transfer'}
   Write-Host "[CASE_PASS] $c cycles=$n post=$post bits=$bits"
 }
 $m=Get-Content "$run/manifest.json" -Raw|ConvertFrom-Json
 if((Get-FileHash $old).Hash -ne $m.refSha256 -or (Get-FileHash $new).Hash -ne $m.candidateSha256){throw 'Source changed while testing; rerun the intended snapshot'}
 "[RUN_PASS] mode=$Mode cases=$($cases -join ',')" | Tee-Object -FilePath "$run/result.txt"
} catch {"[RUN_FAIL] $_" | Set-Content "$run/result.txt";throw} finally {Stop-Transcript|Out-Null}
