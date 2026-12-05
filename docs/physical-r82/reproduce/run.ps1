param([Parameter(Mandatory)][ValidateSet('ooc','ps')][string]$Job)
$ErrorActionPreference='Stop';Set-Location $PSScriptRoot
if(Test-Path "log-$Job"){throw "Will not overwrite an existing log-$Job"}
if($Job -eq 'ps'){
  if((Get-FileHash seed.sha256).Hash -ne 'C517D6EBD2455D7125778F98BFB77A3FFC7A8D3069708CC4B06C3A6279744DD3' -or @(Get-ChildItem seed -Recurse -File).Count -ne 471){throw 'Unexpected seed manifest or extra/missing seed files'}
}
$lists=@(@{path='inputs.sha256';dir='src'});if($Job -eq 'ps' -and (Test-Path seed.sha256)){$lists+=@{path='seed.sha256';dir='seed'}}
foreach($entry in $lists){foreach($line in Get-Content $entry.path){$hash,$rel=$line -split '  ',2;if((Get-FileHash (Join-Path $entry.dir $rel)).Hash -ne $hash){throw "Hash mismatch: $rel"}}}
$log=New-Item -ItemType Directory "log-$Job";Set-Location $log
$env:TEMP=$env:TMP=(New-Item -ItemType Directory tmp).FullName
$bin='C:\Xilinx\2025.1\Vivado\bin';$env:PATH="$bin;$env:PATH"
& "$bin\vivado.bat" -mode batch -source "$PSScriptRoot/build.tcl" -tclargs $Job
$rc=$LASTEXITCODE;"$(Get-Date -Format o) exit=$rc"|Set-Content "$PSScriptRoot/$Job.status";exit $rc
