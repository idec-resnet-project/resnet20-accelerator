param([Parameter(Mandatory,Position=0)][string]$Zip)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$check="$PSScriptRoot/../../scripts/check-upstream.ps1"
$temp=Join-Path ([IO.Path]::GetTempPath()) ('r7-upstream-'+[guid]::NewGuid()+'.zip')
try {
    if ((& $check $Zip | Out-String) -notmatch ': 0 file\(s\) differ') {throw 'Expected unmodified upstream 1.0.0'}
    Copy-Item -LiteralPath $Zip -Destination $temp
    # Windows에 풀면 두 경로가 합쳐질 수 있어 ZIP 엔트리를 직접 바꾼다. 파일 내용은 그대로 복사한다.
    $z=[IO.Compression.ZipFile]::Open($temp,'Update')
    try {
        $old=$z.Entries | Where-Object FullName -clike '*/rtl/compute/controller.sv' | Select-Object -First 1
        $lower=$old.FullName; $upper=$lower.Replace('/controller.sv','/Controller.sv')
        $src=$old.Open(); $dst=$z.CreateEntry($upper).Open()
        try {$src.CopyTo($dst)} finally {$dst.Dispose();$src.Dispose()}
        $old.Delete()
    } finally {$z.Dispose()}
    $diff=& $check $temp | Out-String -Width 240
    if ($diff -cnotmatch 'added\s+rtl/compute/Controller\.sv\s+removed\s+rtl/compute/controller\.sv' -or $diff -notmatch ': 2 file\(s\) differ'){throw $diff}
    Write-Output 'PASS: case-only rename -> added Controller.sv, removed controller.sv (ordinal order)'
    $z=[IO.Compression.ZipFile]::Open($temp,'Update')
    try {$null=$z.CreateEntry($lower)} finally {$z.Dispose()}
    $diff=& $check $temp | Out-String -Width 240
    if ($diff -cnotmatch 'added\s+rtl/compute/Controller\.sv\s+changed\s+rtl/compute/controller\.sv' -or $diff -notmatch ': 2 file\(s\) differ'){throw $diff}
    Write-Output 'PASS: both case variants accepted as separate paths'
    $z=[IO.Compression.ZipFile]::Open($temp,'Update')
    try {$null=$z.CreateEntry($upper)} finally {$z.Dispose()}
    try {& $check $temp | Out-Null;throw 'Accepted an exact duplicate'}
    catch {if ($_.Exception.Message -cne 'Duplicate archive path: rtl/compute/Controller.sv'){throw}}
    Write-Output 'PASS: identical archive path rejected'
} finally {if (Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp}}
