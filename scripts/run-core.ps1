param([ValidateSet('toy','resnet20')][string[]]$Models=@('toy','resnet20'),
      [ValidateRange(0,1000)][int]$InputGap=0, [switch]$NegativeControl,
      [string]$Out="$PSScriptRoot/../verification/core/results")
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$false
if (!$Models.Count) { throw 'Select a model' }
$root=(Get-Item "$PSScriptRoot/..").FullName
$Out=(New-Item -Force -ItemType Directory $Out).FullName
$build=(New-Item -ItemType Directory (Join-Path $env:TEMP ('core-'+[guid]::NewGuid().ToString('N').Substring(0,8)))).FullName
$save=$env:VERILATOR_ROOT
Push-Location $root
try {
    $wheel=(Get-Item 'verification/tools/verilator-5.48.0-py3-none-win_amd64.whl').FullName
    if ((Get-FileHash $wheel).Hash -ne 'E03AAD7E023BBE585F909276F3C03AF66F7EDE72155F8F75FDAF4F1EC8250E09') { throw 'Unexpected Verilator wheel' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($wheel,"$build/tool")
    $env:VERILATOR_ROOT="$build/tool/verilator"
    $inc="$env:VERILATOR_ROOT/include"
    $ver="$env:VERILATOR_ROOT/bin/verilator_bin.exe"
    $vc=if($env:VCVARS64){$env:VCVARS64}else{& "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -find 'VC\Auxiliary\Build\vcvars64.bat' | Select-Object -First 1}
    if (!$vc) { throw 'Install MSVC C++ Build Tools or set VCVARS64' }
    $ErrorActionPreference='Continue' # Windows PowerShell represents native stderr as error records.
    & $ver --cc --timing --main --top-module tb_core --Mdir "$build/obj" -Wno-fatal -f tb/tb_core/tb_core.f *> "$Out/elaborate.log"
    $ErrorActionPreference='Stop'
    if ($LASTEXITCODE) { throw "Verilator failed: $Out/elaborate.log" }
    $expected=@(Get-Content rtl/profile.f | Where-Object { $_ -match '\S' }) + 'tb/tb_core/tb_core.sv'
    $actual=@(Get-Content "$build/obj/Vtb_core__verFiles.dat" | ForEach-Object { if ($_ -match '^S .*"([^\"]+\.(?:v|sv))"$') { $Matches[1].Replace('\','/') } } | Where-Object { $_ -ne "$inc/verilated_std.sv".Replace('\','/') })
    if (Compare-Object $expected $actual) { throw "Unexpected DUT or missing source: $actual" }
    $actual | Set-Content "$Out/loaded-rtl.txt"
    Push-Location "$build/obj"
    try {
        @('/nologo /EHsc /std:c++20 /O2 /MP4 /bigobj /D_CRT_SECURE_NO_WARNINGS /DVL_TIME_CONTEXT /Fecore.exe'; "/I`"$inc`""; "/I`"$inc/vltstd`""; Get-ChildItem Vtb_core*.cpp | ForEach-Object { '"'+$_.Name+'"' }; 'verilated','verilated_threads','verilated_timing' | ForEach-Object { '"'+$inc+'/'+$_+'.cpp"' }) | Set-Content cl.rsp -Encoding ascii
        cmd /d /c "call `"$vc`" >nul && cl @cl.rsp > `"$Out/compile.log`" 2>&1"
        if ($LASTEXITCODE) { throw "MSVC failed: $Out/compile.log" }
    } finally { Pop-Location }
    foreach ($model in $Models) {
        $log="$Out/$model-gap$InputGap.log"
        & "$build/obj/core.exe" "+MODEL=$model" "+input_gap=$InputGap" *> $log
        if ($LASTEXITCODE -or !(Select-String -SimpleMatch '[ PASS ] ALL TESTS PASSED' $log -Quiet) -or !(Select-String -SimpleMatch "$model exact logits" $log -Quiet)) { throw "Model failed: $log" }
        Get-Content $log | Select-String 'PERF|Q5.10 logits|SNR =|exact logits'
    }
    if ($NegativeControl) {
        # Toy's final three int16 words are FC biases. Change class 0 by one LSB in a temporary copy.
        $bytes=[IO.File]::ReadAllBytes((Get-Item 'tb/libs/models/toy/data/weight.bin').FullName)
        $idx=$bytes.Length-6
        [BitConverter]::GetBytes([int16]([BitConverter]::ToInt16($bytes,$idx)+1)).CopyTo($bytes,$idx)
        [IO.File]::WriteAllBytes("$build/bad.bin",$bytes)
        $log="$Out/toy-negative.log"
        $ErrorActionPreference='Continue'
        & "$build/obj/core.exe" '+MODEL=toy' "+weight_path=$build/bad.bin" *> $log
        $code=$LASTEXITCODE; $ErrorActionPreference='Stop'
        if (!$code -or !(Select-String -SimpleMatch 'Exact logit 0: expected 752, got 753' $log -Quiet) -or !(Select-String -SimpleMatch '[ PASS ] logit SNR' $log -Quiet) -or (Select-String -SimpleMatch 'ALL TESTS PASSED' $log -Quiet)) { throw "Negative control failed: $log" }
        Write-Host "Negative control rejected the 1-LSB error (simulator exit $code)"
    }
} finally { Pop-Location; $env:VERILATOR_ROOT=$save; Remove-Item -LiteralPath $build -Recurse -Force }
