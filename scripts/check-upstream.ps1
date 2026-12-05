param([Parameter(Mandatory=$true,Position=0)][string]$Zip)
# Compare only the integration surface, never extract or overwrite source files.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
# Git과 ZIP에서 대소문자가 다른 이름은 별개 경로다. 기준 목록·ZIP·출력 순서에 같은 비교 규칙을 쓴다.
$ordinal=[StringComparer]::Ordinal
$old=[Collections.Generic.Dictionary[string,string]]::new($ordinal)
foreach($row in (Import-Csv "$PSScriptRoot/../docs/upstream-1.0.0.csv")){
 # 기준 CSV에 같은 철자의 경로가 두 번 있으면 마지막 해시로 덮어쓰지 않고 중단한다.
 if($old.ContainsKey($row.path)){throw "Duplicate baseline path: $($row.path)"}; $old.Add($row.path,$row.sha256)
}
$z=[IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $Zip).Path); $new=[Collections.Generic.Dictionary[string,string]]::new($ordinal); $sha=[Security.Cryptography.SHA256]::Create()
try { foreach($e in $z.Entries){
 # 추적 디렉터리 자체의 대소문자가 바뀌어도 삭제와 추가를 모두 보여준다.
 # ZIP 최상위 폴더 한 단계만 떼고 파일을 고른다. 추적 범위 필터는 대소문자를 무시하지만 키는 원래 철자를 보존한다.
 $n=$e.FullName -replace '^[^/]+/',''; if(!$e.Name -or $n -inotmatch '^(rtl/|tb/|verification/|scripts/|fpga/zedboard/|utiles/|Makefile$)'){continue}
 # ZIP을 풀지 않고 엔트리 바이트의 SHA256을 계산한다. 대소문자까지 같은 경로가 겹치면 비교 자체를 중단한다.
 if($new.ContainsKey($n)){throw "Duplicate archive path: $n"};$stream=$e.Open();try{$new[$n]=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')}finally{$stream.Dispose()}
} } finally {$sha.Dispose();$z.Dispose()}
# 두 대표 경로가 모두 없으면 지원 대상 ZIP으로 보지 않는다. 전체 디렉터리 구조를 검증하는 조건은 아니다.
if(!$new.ContainsKey('rtl/compute/controller.sv') -and !$new.ContainsKey('tb/tb_core/tb_core.sv')){throw 'Not a supported single-root branch ZIP'}
$paths=[Collections.Generic.SortedSet[string]]::new($old.Keys,$ordinal)
# 경로 합집합을 순서대로 돌아야 ZIP에만 있는 추가와 기준에만 있는 삭제를 모두 찾는다.
$paths.UnionWith($new.Keys)
$changes=@(foreach($n in $paths){
 # 양쪽에 경로가 있고 해시가 다르면 changed다. 차이는 목록과 건수로 보고하며 그 자체로 예외를 던지지는 않는다.
 if($old[$n] -eq $new[$n]){continue};$status=if(!$new.ContainsKey($n)){'removed'}elseif(!$old.ContainsKey($n)){'added'}else{'changed'};[pscustomobject]@{status=$status;path=$n}
});$changes|Format-Table -AutoSize;Write-Output ("Compared upstream 1.0.0 against archive: {0} file(s) differ in tracked paths. No files written." -f $changes.Count)
