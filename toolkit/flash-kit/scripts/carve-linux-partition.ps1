# Rebuild D: and carve the Linux partition.
# NOTE: diskpart's size= parameter is in MEGABYTES, not bytes.
param(
  [int]$DataMB = 57200,
  [int]$LinuxMB = 10240
)
$ErrorActionPreference = 'Stop'
Start-Transcript -Path 'C:\Users\Administrator\carve2-out.txt' -Append | Out-Null
function Log($m) { Write-Host ("[{0}] {1}" -f (Get-Date -Format HH:mm:ss), $m) }

$staged = Get-ChildItem 'C:\Dstage' -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum
Log ("staged payload: {0} files, {1:N0} bytes" -f $staged.Count, $staged.Sum)
if ($staged.Count -lt 100) { throw "staging incomplete - aborting" }

$disk = Get-Disk | Where-Object { $_.Number -eq 0 } | Select-Object -First 1
$parts = Get-Partition -DiskNumber 0 | Sort-Object Offset
$end = 0
foreach ($p in $parts) { if (($p.Offset + $p.Size) -gt $end) { $end = $p.Offset + $p.Size } }
$free = $disk.Size - $end
Log ("disk {0:N0} bytes, partitions end at {1:N0}, free {2:N0} ({3:N0} MB)" -f $disk.Size, $end, $free, ($free/1MB))
$need = ($DataMB + $LinuxMB) * 1MB
if ($need -gt $free) { throw "requested $need bytes > free $free bytes" }
Log ("D: will be {0} MB, Linux {1} MB, leftover {2:N0} bytes" -f $DataMB, $LinuxMB, ($free - $need))

$dp = @(
  'select disk 0'
  ("create partition primary size={0}" -f $DataMB)
  'format fs=ntfs quick label=Data'
  'assign letter=D'
  ("create partition primary size={0}" -f $LinuxMB)
  'exit'
)
$dpFile = 'C:\Users\Administrator\carve2.txt'
$dp | Set-Content -Path $dpFile -Encoding ASCII
Log "running diskpart ..."
$out = & diskpart /s $dpFile 2>&1 | Out-String
Write-Host $out

$parts = Get-Partition -DiskNumber 0 | Sort-Object Offset
foreach ($p in $parts) { Log ("partition {0}  offset {1:N0}  size {2:N0}  type {3}  letter {4}" -f $p.PartitionNumber, $p.Offset, $p.Size, $p.Type, $p.DriveLetter) }

# tag the last partition as Linux filesystem
$last = $parts | Select-Object -Last 1
if ($last.Size -eq ($LinuxMB * 1MB)) {
  Set-Partition -DiskNumber 0 -PartitionNumber $last.PartitionNumber -GptType '{4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709}'
  Log ("partition {0} tagged Linux filesystem ({1:N0} bytes)" -f $last.PartitionNumber, $last.Size)
} else {
  Log ("WARNING: last partition size {0:N0} != expected {1:N0}" -f $last.Size, ($LinuxMB * 1MB))
}

Log "`n=== final layout ==="
Get-Partition -DiskNumber 0 | Format-Table PartitionNumber,DriveLetter,Offset,Size,Type,GptType -AutoSize
Get-Volume | Format-Table DriveLetter,FileSystemLabel,FileSystem,Size,SizeRemaining -AutoSize
Log "CARVE2_DONE"
