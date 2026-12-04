param([ValidateSet('ooc','ps','check')][string]$Job='ooc',[switch]$Build)
$ErrorActionPreference='Stop'
$log=New-Item -ItemType Directory -Force "$PSScriptRoot/_gen/log-$Job"
Push-Location $log
try {
    if ($Job -eq 'check') {& vivado.bat -mode batch -source "$PSScriptRoot/check.tcl"}
    else {
        $argsList=@($Job); if($Build){$argsList+='build'}
        & vivado.bat -mode batch -source "$PSScriptRoot/project.tcl" -tclargs @argsList
    }
    if($LASTEXITCODE){throw "Vivado $Job failed; see $log/vivado.log"}
} finally {Pop-Location}
