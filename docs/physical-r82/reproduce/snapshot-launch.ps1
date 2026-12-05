param([Parameter(Mandatory)][switch]$ParentReady,[string]$ControllerSHA='',[string]$Source='C:\work\SingleMAC-R8_2-hoseop-acc48')
if(!$ParentReady){throw 'Parent ready is required'}
$ErrorActionPreference='Stop'
Set-Location $PSScriptRoot
if(Test-Path src){throw 'Snapshot exists; refusing overwrite. Reproduce in a clean directory.'}
$profile=@((Get-Content "$Source/rtl/profile.f").Trim() | Where-Object {$_ -and !$_.StartsWith('#')})
if($profile.Count -eq 0 -or @($profile|Sort-Object -Unique).Count -ne $profile.Count -or @($profile | Where-Object {$_ -notmatch '^rtl/(\w+/)*\w+\.(sv|v)$'}).Count){throw 'Unexpected manifest'}
$board='fpga/zedboard';$boardFiles=@('project.tcl','ps.tcl','master.xdc','ooc_100mhz.xdc','fabric.v')+@(Get-ChildItem "$Source/$board/boards" -File -Recurse | ForEach-Object {[IO.Path]::GetRelativePath("$Source/$board",$_.FullName).Replace('\','/')})
$inputs=@('rtl/profile.f')+$profile+@($boardFiles|ForEach-Object {"$board/$_"})
$hashes=@{};foreach($f in $inputs){$hashes[$f]=(Get-FileHash "$Source/$f").Hash}
if($ControllerSHA -and $hashes['rtl/compute/controller.sv'] -ne $ControllerSHA){throw 'Controller does not match approved SHA'}
$canonical=(Get-Content "$Source/$board/ps.tcl"|Where-Object {$_ -notmatch '^\s*(#|$)'}) -join "`n"
$psHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($canonical)))
foreach($line in Get-Content seed-board.sha256){$h,$rel=$line -split '  ',2;$actual=if($rel -eq 'ps.tcl:noncomment'){$psHash}else{$hashes["$board/$rel"]};if($actual -ne $h){throw "Board seed incompatible: $rel"}}
foreach($f in $inputs){$dest="src/$f";New-Item -ItemType Directory -Force (Split-Path $dest)|Out-Null;Copy-Item "$Source/$f" $dest;if((Get-FileHash $dest).Hash -ne $hashes[$f]){throw "Input changed during copy: $f"};(Get-Item $dest).IsReadOnly=$true}
foreach($f in $inputs){if((Get-FileHash "$Source/$f").Hash -ne $hashes[$f]){throw "Source changed during snapshot: $f"}}
$profile|ForEach-Object {"$($hashes[$_])  $_"}|Set-Content rtl.sha256 -Encoding ascii
$inputs|ForEach-Object {"$($hashes[$_])  $_"}|Set-Content inputs.sha256 -Encoding ascii
Set-Content -LiteralPath source-root.txt -Value ([IO.Path]::GetFullPath($Source)) -Encoding utf8NoBOM
"$(Get-Date -Format o) source=$Source work=$PSScriptRoot"|Set-Content snapshot.txt
$runner=(Get-Command pwsh).Source
$jobs=foreach($job in 'ps','ooc') {Start-Process $runner -WorkingDirectory $PSScriptRoot -ArgumentList @('-NoProfile','-File',"$PSScriptRoot/run.ps1",$job) -RedirectStandardOutput "$PSScriptRoot/$job.console.log" -RedirectStandardError "$PSScriptRoot/$job.stderr.log" -PassThru}
$jobs | Select-Object Id,StartTime
foreach($j in $jobs){$j.WaitForExit()};if(@($jobs|Where-Object {$_.ExitCode -ne 0}).Count){throw 'Build failed; inspect job status files and reports'}
& "$PSScriptRoot/summarize.ps1"
