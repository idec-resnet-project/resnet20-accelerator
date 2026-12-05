param([ValidateSet('ooc','ps','check')][string]$Job='ooc',[switch]$Build)
$ErrorActionPreference='Stop'
# Vivado 로그는 작업별 _gen/log-*에 둔다. check와 프로젝트 생성이 같은 로그를 덮어쓰지 않게 한다.
$log=New-Item -ItemType Directory -Force "$PSScriptRoot/_gen/log-$Job"
Push-Location $log
try {
    # check는 새로 합성하지 않고 저장된 두 XPR의 소스·제약·최상위·BD 구성을 검사한다.
    if ($Job -eq 'check') {& vivado.bat -mode batch -source "$PSScriptRoot/check.tcl"}
    else {
        # 기본값은 프로젝트 생성만 한다. -Build를 주면 OOC는 배선까지, PS는 비트스트림과 XSA 배포 검사까지 수행한다.
        $argsList=@($Job); if($Build){$argsList+='build'}
        & vivado.bat -mode batch -source "$PSScriptRoot/project.tcl" -tclargs @argsList
    }
    if($LASTEXITCODE){throw "Vivado $Job failed; see $log/vivado.log"}
} finally {Pop-Location}
