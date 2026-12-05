param([string]$Replay="$PSScriptRoot/build/replay.exe", [string]$OutLog=([IO.Path]::Combine([IO.Path]::GetTempPath(),'r82-cifar-'+[guid]::NewGuid()+'.log')))
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot/../../..").Path
$cases=@(Import-Csv "$PSScriptRoot/cases.csv");$dirs=@($cases|%{Join-Path "$PSScriptRoot/cases" $_.dir})
for($i=0;$i -lt $cases.Count;$i++){if((Get-FileHash "$($dirs[$i])/image.hex").Hash -ne $cases[$i].input_sha256){throw "changed image $i"}}
& $Replay "$root/tb/libs/models/resnet20/data/weight.bin" "$PSScriptRoot/commands.txt" @dirs *> $OutLog
if($LASTEXITCODE -ne 0 -or !(Select-String '^RTL_TRANSPORT_COMPLETE' $OutLog -Quiet)){throw "Replay failed: $OutLog"}
$raw=@(Select-String '^raw=' $OutLog |% {$_.Line.Substring(4).Trim()});$tops=@(Select-String ' top1=(\d+) reference_top1=' $OutLog |% {[int]$_.Matches[0].Groups[1].Value})
if($raw.Count -ne 10 -or $tops.Count -ne 10){throw 'Incomplete outputs'}
for($i=0;$i -lt 10;$i++){if($raw[$i] -ne $cases[$i].reference_raw -or $tops[$i] -ne [int]$cases[$i].label){throw "Mismatch $($cases[$i].dir)"};Write-Output "PASS $($cases[$i].dir): $($raw[$i])"}
Write-Output "PASS: 10 images, 100 exact signed Q5.10 logits, one initial reset, 30 commands per image. $OutLog"