param([Parameter(Mandatory)][string]$Dir,[ValidateSet('setup','hold')][string]$Kind)
$ErrorActionPreference='Stop'
$report=Get-Content "$Dir/$Kind.rpt"
$first=$report|Select-String '^Slack ' | Select-Object -First 1
if(!$first -or $first.Line -notmatch ':\s+(-?\d+\.\d+)ns'){throw "Missing $Kind slack"};$slack=[decimal]$Matches[1]
$gate=Get-Content "$Dir/gate.txt" -Raw;$metric=if($Kind -eq 'setup'){'WNS'}else{'WHS'}
if($gate -notmatch "\b$metric=(-?\d+\.\d+)" -or [decimal]$Matches[1] -ne $slack){throw "$Kind path slack differs from design summary"}
$report[($first.LineNumber-1)..($first.LineNumber+24)] | Where-Object {$_ -match '^Slack |^  (Source:|Destination:|Path Group:|Path Type:|Requirement:|Data Path Delay:|Logic Levels:)'}
# The second and third Location separators isolate data nets, excluding both clock trees.
$sep=0;$nets=foreach($l in $report[($first.LineNumber-1)..($report.Count-1)]){
  if($l -match '^\s+-{10,}\s+-{5,}'){$sep++;if($sep -eq 3){break};continue}
  if($sep -eq 2 -and $l -match '^\s*net \(fo=(\d+)[^)]*\)\s+(-?[\d.]+)\s+[-\d.]+\s+(\S.+?)\s*$'){[pscustomobject]@{fo=$Matches[1];incr=[decimal]$Matches[2];name=$Matches[3]}}
}
if($sep -ne 3){throw "Unrecognized $Kind data-path table layout"};if($nets){$top=$nets|Sort-Object incr -Descending|Select-Object -First 1;"  Largest data net:       $($top.name) (incr=$($top.incr.ToString('0.000'))ns, fanout=$($top.fo); full ordered nets: $Kind.rpt)"}else{'  No separately listed data net; see full cell-arc table.'}
