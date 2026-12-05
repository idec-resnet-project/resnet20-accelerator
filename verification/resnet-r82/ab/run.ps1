param([switch]$Oracle,[string]$Root=(Resolve-Path "$PSScriptRoot/../../..").Path,[string]$Ref=(Join-Path (Split-Path $Root) "SingleMAC-R8_1-hoseop-acc48"),[string]$Bin='C:/Xilinx/2025.1/Vivado/bin')
$ErrorActionPreference='Stop'; if ($Oracle){$Root=$Ref}; $tag=if($Oracle){'oracle'}else{'candidate'}; $out=Join-Path $PSScriptRoot $tag; $null=New-Item -ItemType Directory $out -Force
Push-Location $out
try {
$rtl="$Root/rtl/compute/controller.sv";$reg="$Root/rtl/compute/axi_lite_reg.v";$fixture="$Ref/hw/sw/fixtures/resnet20";$replay="$Ref/hw/sw/fixtures/replay.txt";$inputs=@($rtl,$reg,"$fixture/model_program.svh",$replay,"$PSScriptRoot/contract.sv");$hash=Get-FileHash $inputs
# Board's replay has two independent model blocks; select the 30-row block only.
$rows=(Get-Content $replay | Where-Object {$_ -like 'cmd *'} | Select-Object -Last 30);if($rows.Count -ne 30){throw 'incomplete replay'}; $rows | ForEach-Object {if($_ -notmatch '^cmd (\d+) 0x(\w+) DONE f/k/b/out (\d+)/(\d+)/(\d+)/(\d+)$'){throw $_};'{0} {1} {2} {3} {4} {5}' -f $Matches[1],$Matches[2],$Matches[3],$Matches[4],$Matches[5],$Matches[6]} | Set-Content -Encoding ascii replay.dat
& "$Bin/xvlog.bat" -sv -i $fixture $reg $rtl "$PSScriptRoot/contract.sv" -log compile.log; if($LASTEXITCODE){throw 'compile'}
& "$Bin/xelab.bat" work.contract -s contract -timescale 1ns/1ps -log elaborate.log; if($LASTEXITCODE){throw 'elaborate'}
$argsim=@('-runall','-log','sim.log');if($Oracle){$argsim+=@('-testplusarg','ORACLE')}; & "$Bin/xsim.bat" contract @argsim; $exit=$LASTEXITCODE
$lines=@("rtl $($hash[0].Hash) $rtl", "fixture $($hash[2].Hash)","replay $($hash[3].Hash)") + @((Select-String -Path sim.log -Pattern '^(ROW|NEG|TRACE|CHECK|ALT|TOTAL|PASS|FAIL|Fatal:)').Line); $lines | Set-Content -Encoding ascii "$PSScriptRoot/$tag.log"; if ($exit -or -not ($lines -match '^PASS ')){throw 'contract failed; see compact .log'}
if(Compare-Object $hash (Get-FileHash $inputs) -Property Path,Hash){throw 'input changed mid-run'}
}finally{Pop-Location}
