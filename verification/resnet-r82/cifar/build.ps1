param([string]$Project=(Resolve-Path "$PSScriptRoot/../../..").Path)
$ErrorActionPreference='Stop'; $PSNativeCommandUseErrorActionPreference=$false
Set-Location $PSScriptRoot
$b=(New-Item -Force -ItemType Directory build).FullName
$env:TMP=$env:TEMP=$b
$w="$Project/verification/tools/verilator-5.48.0-py3-none-win_amd64.whl"
if((Get-FileHash $w).Hash -ne 'E03AAD7E023BBE585F909276F3C03AF66F7EDE72155F8F75FDAF4F1EC8250E09'){throw 'wheel hash'}
if(!(Test-Path "$b/tool")){[IO.Compression.ZipFile]::ExtractToDirectory($w,"$b/tool")}
$env:VERILATOR_ROOT="$b/tool/verilator";$inc="$env:VERILATOR_ROOT/include"
$files=@(Get-Content "$Project/rtl/profile.f" |? {$_ -match '\S'} |% {(Get-Item (Join-Path $Project $_)).FullName})
$incs=@($files|% {Split-Path $_}|Sort-Object -Unique|% {"-I$_"})
Get-FileHash -LiteralPath $files|select Path,Hash|Export-Csv sources.csv -NoTypeInformation
Push-Location $b
try {
& "$env:VERILATOR_ROOT/bin/verilator_bin.exe" --cc --Mdir $b --top-module axi_bottleneck -Wno-fatal @incs @files *> elaborate.log
if($LASTEXITCODE){throw 'verilator failed: build/elaborate.log'}
$loaded=@(Get-Content Vaxi_bottleneck__verFiles.dat|% {if($_ -match '^S .*"([^"]+\.(?:v|sv))"$'){[IO.Path]::GetFullPath($Matches[1])}}|? {$_ -ne [IO.Path]::GetFullPath("$inc/verilated_std.sv")})
if(Compare-Object $files $loaded){throw 'R8.2 profile does not match compiled sources'}
$loaded |Set-Content loaded-rtl.txt
$cpp=@((Get-ChildItem Vaxi*.cpp).FullName)+@("$inc/verilated.cpp","$inc/verilated_threads.cpp","$inc/verilated_dpi.cpp","$PSScriptRoot/replay.cpp")
@('/nologo /EHsc /std:c++20 /O2 /MP4 /bigobj /D_CRT_SECURE_NO_WARNINGS /Fereplay.exe'; "/I`"$b`""; "/I`"$inc`""; "/I`"$inc/vltstd`""; $cpp|% {'"'+$_+'"'})|Set-Content cl.rsp -Encoding ascii
$vc=& "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -find 'VC\Auxiliary\Build\vcvars64.bat' |Select -First 1
cmd /d /c "call `"$vc`" >nul && cl @cl.rsp > compile.log 2>&1"
if($LASTEXITCODE){throw 'MSVC: build/compile.log'}
} finally {Pop-Location}
