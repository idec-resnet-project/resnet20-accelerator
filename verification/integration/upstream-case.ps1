param([Parameter(Mandatory,Position=0)][string]$Zip)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$check="$PSScriptRoot/../../scripts/check-upstream.ps1"
$temp=Join-Path ([IO.Path]::GetTempPath()) ('r7-upstream-'+[guid]::NewGuid()+'.zip')
try {
    # 원본 ZIP이 기준과 차이 0건일 때만 시작한다. 그래야 뒤의 두 차이가 이름 변경에서 나왔는지 구분할 수 있다.
    if ((& $check $Zip | Out-String) -notmatch ': 0 file\(s\) differ') {throw 'Expected unmodified upstream 1.0.0'}
    Copy-Item -LiteralPath $Zip -Destination $temp
    # Windows에 풀면 두 경로가 합쳐질 수 있어 ZIP 엔트리를 직접 바꾼다. 파일 내용은 그대로 복사한다.
    $z=[IO.Compression.ZipFile]::Open($temp,'Update')
    try {
        # -clike는 대소문자를 구분한다. 기존 소문자 엔트리만 찾아 내용은 보존하고 첫 글자의 대소문자만 바꾼다.
        $old=$z.Entries | Where-Object FullName -clike '*/rtl/compute/controller.sv' | Select-Object -First 1
        $lower=$old.FullName; $upper=$lower.Replace('/controller.sv','/Controller.sv')
        $src=$old.Open(); $dst=$z.CreateEntry($upper).Open()
        try {$src.CopyTo($dst)} finally {$dst.Dispose();$src.Dispose()}
        $old.Delete()
    } finally {$z.Dispose()}
    $diff=& $check $temp | Out-String -Width 240
    # 종료 여부가 아니라 출력의 대소문자·순서·총수를 본다. 이름만 바뀐 파일도 추가와 삭제 두 건이어야 한다.
    if ($diff -cnotmatch 'added\s+rtl/compute/Controller\.sv\s+removed\s+rtl/compute/controller\.sv' -or $diff -notmatch ': 2 file\(s\) differ'){throw $diff}
    Write-Output 'PASS: case-only rename -> added Controller.sv, removed controller.sv (ordinal order)'
    $z=[IO.Compression.ZipFile]::Open($temp,'Update')
    # 소문자 이름으로 길이 0인 엔트리를 되살린다. 이제 소문자는 내용 변경, 대문자는 추가로 남아야 한다.
    try {$null=$z.CreateEntry($lower)} finally {$z.Dispose()}
    $diff=& $check $temp | Out-String -Width 240
    if ($diff -cnotmatch 'added\s+rtl/compute/Controller\.sv\s+changed\s+rtl/compute/controller\.sv' -or $diff -notmatch ': 2 file\(s\) differ'){throw $diff}
    Write-Output 'PASS: both case variants accepted as separate paths'
    $z=[IO.Compression.ZipFile]::Open($temp,'Update')
    try {$null=$z.CreateEntry($upper)} finally {$z.Dispose()}
    # 같은 대문자 경로를 한 번 더 넣었을 때만 중복이다. 거부하지 않거나 다른 예외가 나면 아래 catch가 다시 던진다.
    try {& $check $temp | Out-Null;throw 'Accepted an exact duplicate'}
    catch {if ($_.Exception.Message -cne 'Duplicate archive path: rtl/compute/Controller.sv'){throw}}
    Write-Output 'PASS: identical archive path rejected'
} finally {if (Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp}}
