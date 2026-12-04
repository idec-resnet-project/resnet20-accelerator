param([Parameter(Mandatory=$true,Position=0)][string]$Zip)
# Compare only the integration surface, never extract or overwrite source files.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
# Git과 ZIP에서 대소문자가 다른 이름은 별개 경로다. 기준 목록·ZIP·출력 순서에 같은 비교 규칙을 쓴다.
$ordinal=[StringComparer]::Ordinal
$old=[Collections.Generic.Dictionary[string,string]]::new($ordinal)
foreach($row in (Import-Csv "$PSScriptRoot/../docs/upstream-1.0.0.csv")){
 if($old.ContainsKey($row.path)){throw "Duplicate baseline path: $($row.path)"}; $old.Add($row.path,$row.sha256)
}
$z=[IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $Zip).Path); $new=[Collections.Generic.Dictionary[string,string]]::new($ordinal); $sha=[Security.Cryptography.SHA256]::Create()
try { foreach($e in $z.Entries){
 # 추적 디렉터리 자체의 대소문자가 바뀌어도 삭제와 추가를 모두 보여준다.
 $n=$e.FullName -replace '^[^/]+/',''; if(!$e.Name -or $n -inotmatch '^(rtl/|tb/|verification/|scripts/|fpga/zedboard/|utiles/|Makefile$)'){continue}
 if($new.ContainsKey($n)){throw "Duplicate archive path: $n"};$stream=$e.Open();try{$new[$n]=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')}finally{$stream.Dispose()}
} } finally {$sha.Dispose();$z.Dispose()}
if(!$new.ContainsKey('rtl/compute/controller.sv') -and !$new.ContainsKey('tb/tb_core/tb_core.sv')){throw 'Not a supported single-root branch ZIP'}
$paths=[Collections.Generic.SortedSet[string]]::new($old.Keys,$ordinal)
$paths.UnionWith($new.Keys)
$changes=@(foreach($n in $paths){
 if($old[$n] -eq $new[$n]){continue};$status=if(!$new.ContainsKey($n)){'removed'}elseif(!$old.ContainsKey($n)){'added'}else{'changed'};[pscustomobject]@{status=$status;path=$n}
});$changes|Format-Table -AutoSize;Write-Output ("Compared upstream 1.0.0 against archive: {0} file(s) differ in tracked paths. No files written." -f $changes.Count)
