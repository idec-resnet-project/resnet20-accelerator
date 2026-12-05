$ErrorActionPreference='Stop'; Push-Location $PSScriptRoot
try {
  $manifest=@(Get-Content inputs.sha256); foreach($line in $manifest){$h,$rel=$line -split '  ',2;if((Get-FileHash "src/$rel").Hash -ne $h){throw "Pinned input changed: $rel"}}
  if(@(Get-Content rtl.sha256).Count -ne @(Get-Content src/rtl/profile.f | Where-Object {$_ -notmatch '^\s*(#|$)'}).Count){throw 'Incorrect RTL count'}
  $live=Get-Content source-root.txt -Raw;$live=$live.Trim()
  foreach($line in $manifest){$h,$rel=$line -split '  ',2;if((Get-FileHash "$live/$rel").Hash -ne $h){throw "Production input changed after approved snapshot: $rel"}}
  "$(Get-Date -Format o) all $($manifest.Count) production inputs match immutable snapshot: $live" | Set-Content current-sha-audit.txt -Encoding utf8NoBOM
  $psPass=Get-Content p/PASS.txt;if($psPass -notmatch '\brun=(impl_1|retry)\b'){throw 'No completed PS run'}; & "$PSScriptRoot/verify-package.ps1" -Dir "$PSScriptRoot/p/$($Matches[1])"
  $lines=@('# R8.3 Vivado 2025.1 routed signoff', '', (Get-Content snapshot.txt),'')
  $artifacts=@('rtl.sha256','inputs.sha256','build.tcl','gate.tcl','run.ps1','snapshot-launch.ps1','summarize.ps1')
  $artifacts+=@('verify-package.ps1','implement.tcl','critical-path.ps1','snapshot.txt','source-root.txt','current-sha-audit.txt','REPRODUCE.md');if(Test-Path ps-synth.sha256){$artifacts+=@('ps-synth.sha256','resume-ps.tcl')};if(Test-Path seed.sha256){$artifacts+=@('seed.sha256','seed-board.sha256','seed-origin.txt');$lines+=Get-Content seed-origin.txt;$lines+="Controller SHA256: $((Get-FileHash src/rtl/compute/controller.sv).Hash); input manifest SHA256: $((Get-FileHash inputs.sha256).Hash)"}
  foreach($pair in @(@('o','ooc'),@('p','ps'))){
    $p,$job=$pair;$pass=Get-Content "$p/PASS.txt";if($pass -notmatch '\brun=(impl_1|retry)\b'){throw "Missing PASS for $job"};$dir="$p/$($Matches[1])"
    if((Get-Content "$job.status") -notmatch 'exit=0$'){throw "$job process did not exit successfully"}
    $log=if($job -eq 'ps' -and (Test-Path log-ps-resume/vivado.log)){'log-ps-resume/vivado.log'}elseif($job -eq 'ooc' -and (Test-Path log-ooc-regate/vivado.log)){'log-ooc-regate/vivado.log'}else{"log-$job/vivado.log"};$lines+="## $job"; $lines+="Reports: ``$dir``; final Vivado audit transcript: ``$log``"; $lines+='```text';$lines+=Get-Content "$dir/gate.txt"
    foreach($n in 'setup','hold'){$lines+="Worst $n path:";$lines+=@(& "$PSScriptRoot/critical-path.ps1" -Dir $dir -Kind $n)}
    $lines+=@(Get-Content "$dir/utilization.rpt" | Where-Object {$_ -match '^\| (Slice LUTs\s+\||Slice Registers\s+\||Block RAM Tile\s+\||DSPs\s+\|)'} | Select -Unique)
    $lines+='```'; $lines+='';$artifacts+=@(Get-ChildItem "$dir/*" -File | ForEach-Object {"$dir/$($_.Name)"})
  }
  $lines+='OOC has no external interface delay budget; only internal registered paths are signed off. Board clock, PS/DMA and XDC constraints apply to the integrated result only. No board execution or measurements.'
  $lines|Set-Content SUMMARY.md -Encoding utf8NoBOM
  $artifacts|ForEach-Object {"$((Get-FileHash $_).Hash)  $_"}|Set-Content signoff.sha256 -Encoding ascii
} finally {Pop-Location}
