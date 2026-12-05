param([string]$Root='C:/work/SingleMAC-R8_1-hoseop-acc48',[string]$Tag=('run-'+(Get-Date -Format yyyyMMdd-HHmmss)))
$ErrorActionPreference='Stop'; if($Tag -notmatch '^[\w-]+$'){throw 'Tag must be a fresh folder name'}
$root=(Resolve-Path $Root).Path.Replace('\','/');$w=$PSScriptRoot.Replace('\','/');$lib="$root/tb/libs";$model="$lib/models/toy";$top='tb_axi_bottleneck_toy';$out="$w/$Tag"
if(Test-Path $out){throw "Refusing existing run: $out"};New-Item -ItemType Directory $out | Out-Null;Push-Location $out
try {
 $src=@("$lib/interfaces/axi_lite_if.sv","$lib/interfaces/axis_if.sv","$lib/model_contract_pkg.sv","$model/model_pkg.sv","$lib/uvm/tb_axi_bottleneck_pkg.sv") + @(Get-Content "$root/rtl/profile.f" | Where-Object {$_.Trim()} | ForEach-Object {"$root/$($_.Trim())"}) + @("$root/tb/$top/$top.sv","$w/wave_observer.sv","$w/wave_error.sv")
 $tracked=@($src)+@("$root/rtl/profile.f","$w/run.ps1")+@((Get-ChildItem "$lib/uvm","$model" -Recurse -File | Where-Object Extension -in '.svh','.hex','.bin','.txt').FullName);$before=Get-FileHash -Algorithm SHA256 -LiteralPath $tracked; $before | Select-Object Hash,Path | Export-Csv -NoTypeInformation inputs.sha256.csv
 $src | ForEach-Object {'sv work "'+$_+'"'} | Set-Content -Encoding ascii sources.prj
 Get-FileHash -Algorithm SHA256 "$root/rtl/compute/controller.sv" | ForEach-Object {$_.Hash} | Set-Content controller.sha256
 & xvlog.bat -prj sources.prj -i $lib -i $model -L uvm -log compile.log; if($LASTEXITCODE){throw 'xvlog'}
 & xelab.bat "work.$top" work.wave_observer -L uvm -s toy -timescale 1ns/1ps -log elaborate.log; if($LASTEXITCODE){throw 'xelab toy'}
 & xelab.bat work.wave_error -s neg -timescale 1ns/1ps -log error-elaborate.log; if($LASTEXITCODE){throw 'xelab neg'}
 New-Item -ItemType Directory -Force "inputs/$top",'inputs/libs/models/toy'|Out-Null;Copy-Item "$model/data" inputs/libs/models/toy -Recurse
 & xsim.bat neg -runall -log error.log; if($LASTEXITCODE -or !(Select-String -Path error.log -Pattern '^ERROR_PROBE_PASS$' -Quiet)){throw 'error bench'}
 "-testplusarg TB_DIR=inputs/$top" | Set-Content -Encoding ascii simulate.f; & xsim.bat toy -f simulate.f -sv_seed 1 -runall -log toy.log; if($LASTEXITCODE -or !(Test-Path uvm_test_passed) -or !(Select-String -Path toy.log -Pattern '^WAVE_PASS ' -Quiet)){throw 'toy observer or UVM'}
 $raw=@(foreach($l in Get-Content toy.log){if($l -match '^\[PERF_LOGIT\] index=\d+ raw=(-?\d+)'){$Matches[1]}}) -join ' '
 if($raw -ne (Get-Content "$model/data/reference_r6_q510.txt" -Raw).Trim() -or !(Select-String -Path toy.log -Pattern '^\[PERF_DRAIN\] ready_cycles=[1-9]\d* extra_words=0$' -Quiet)){throw 'golden / drain'}
 (Select-String -Path toy.log -Pattern '^(WAVE|\[PERF)' ).Line | Set-Content wave.log
 if(Compare-Object $before (Get-FileHash -Algorithm SHA256 -LiteralPath $tracked) -Property Path,Hash){throw 'Compiled inputs changed during run'}
 if((Get-FileHash "$root/rtl/compute/controller.sv").Hash -ne (Get-Content controller.sha256)){throw 'Controller changed during run'}
 "PASS $out raw=$raw" | Tee-Object -FilePath verdict.txt
} finally {Pop-Location}



