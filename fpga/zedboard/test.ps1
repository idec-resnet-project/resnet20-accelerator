$ErrorActionPreference='Stop'
$d=$PSScriptRoot; $root=(Resolve-Path "$d/../..").Path
$src=Get-Content "$root/rtl/profile.f" | Where-Object {$_ -and !($_.StartsWith('#'))} | ForEach-Object {Join-Path $root $_}
New-Item -ItemType Directory -Force "$d/_gen/test" | Out-Null; Push-Location "$d/_gen/test"
try { & xvlog.bat -sv @src "$d/fabric.v" "$d/fabric_tb.sv"; if($LASTEXITCODE){throw 'compile failed'}; & xelab.bat --timescale 1ns/1ps --mt 2 fabric_tb -s fabric_test; if($LASTEXITCODE){throw 'elaboration failed'}; & xsim.bat fabric_test -runall; if($LASTEXITCODE -or !(Select-String -Quiet -Path xsim.log -Pattern 'PASS fabric:')){throw 'regression failed'} } finally {Pop-Location}


