param([Parameter(Mandatory)][string]$Dir)
$ErrorActionPreference='Stop'; $root=$PSScriptRoot;$prefix=$root.Replace('\','/')+'/src/'
$scriptFile="$root/p/ps.runs/synth_1/sys_wrapper.tcl";$scriptText=[IO.File]::ReadAllText($scriptFile); $log=[IO.File]::ReadAllText("$root/p/ps.runs/synth_1/runme.log")
$files=@(Get-Content "$root/src/rtl/profile.f" | ForEach-Object {$_.Trim()} | Where-Object {$_ -and !$_.StartsWith('#')})+@('fpga/zedboard/fabric.v')
foreach($rel in $files){if(!$scriptText.Contains($prefix+$rel,[StringComparison]::OrdinalIgnoreCase)){throw "PS synth script missing $rel"}}
foreach($rel in 'rtl/compute/controller.sv','rtl/compute/axi_bottleneck.sv','fpga/zedboard/fabric.v'){if(!$log.Contains($prefix+$rel+':',[StringComparison]::OrdinalIgnoreCase)){throw "Missing fresh synthesis evidence for $rel"}}
if($scriptText -match '(?im)^\s*(?:read_checkpoint|read_edif)\b|(?i:C:/work/(?:r7v2|r81-route-qa|r82-resnet-qa)/)'){throw 'Unexpected historical source or checkpoint read'}
$board=Get-Content "$root/p/ps.srcs/sources_1/bd/sys/sys.bd" -Raw | ConvertFrom-Json -AsHashtable
$tree=$board.design.design_tree.Keys;foreach($name in 'ps','dma','accel','gp','hp','rst'){if($name -notin $tree){throw "BD missing $name"}}
$oocTcl=[IO.File]::ReadAllText("$root/o/ooc.runs/synth_1/axi_bottleneck.tcl");$oocLog=[IO.File]::ReadAllText("$root/o/ooc.runs/synth_1/runme.log")
foreach($rel in $files | Where-Object {$_ -like 'rtl/*'}){if(!$oocTcl.Contains($prefix+$rel,[StringComparison]::OrdinalIgnoreCase)){throw "OOC synthesis missing $rel"}}
if($oocTcl -match '(?im)^\s*(?:read_checkpoint|read_edif)\b|(?i:C:/work/(?:r7v2|r81-route-qa|r82-resnet-qa)/)' -or !$oocLog.Contains($prefix+'rtl/compute/controller.sv:',[StringComparison]::OrdinalIgnoreCase)){throw 'OOC synthesis provenance check failed'}
$bits=Get-ChildItem "$Dir/R8_3-ZedBoard-100MHz.bit"; $xsa=Get-ChildItem "$Dir/R8_3-ZedBoard-100MHz.xsa";$raw=(Get-FileHash $bits).Hash
$archive=[IO.Compression.ZipFile]::OpenRead($xsa.FullName);try{$entry=$archive.GetEntry('sys.hwh');if(!$entry -or !$archive.GetEntry('ps7_init.tcl')){throw 'Missing sys.hwh / PS init'}
$reader=[IO.StreamReader]::new($entry.Open());try{[xml]$hwh=$reader.ReadToEnd()}finally{$reader.Dispose()}
foreach($pair in @(@('accel','fabric'),@('dma','axi_dma'),@('ps','processing_system7'),@('gp','smartconnect'),@('hp','smartconnect'),@('rst','proc_sys_reset'))){$instance,$type=$pair;if(!$hwh.SelectSingleNode("//MODULE[@INSTANCE='$instance' and @MODTYPE='$type']")){throw "XSA handoff missing $instance ($type)"}}
$members=@($archive.Entries|Where-Object {$_.Name -like '*.bit'});if($members.Count -ne 1){throw "XSA bit count $($members.Count)"};$stream=$members[0].Open();try{$hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream))}finally{$stream.Dispose()};if($hash -ne $raw){throw 'XSA bit hash differs'}}finally{$archive.Dispose()}
@("Fresh compile: $scriptFile", "All manifest RTL references and current fabric.v present; actual synth log references current controller, axi_bottleneck, fabric. No historical DCP read.", "BD=$($tree -join ',')", "XSA sys.hwh verified: fabric, axi_dma, processing_system7, two smartconnects, proc_sys_reset; ps7_init.tcl present. OOC synthesis sources verified separately.", "bit SHA256=$raw", "embedded_bit_SHA256=$hash", "XSA SHA256=$((Get-FileHash $xsa).Hash)", "PASS")|Set-Content "$Dir/package-audit.txt" -Encoding ascii
