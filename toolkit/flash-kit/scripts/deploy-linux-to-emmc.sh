#!/bin/bash
# Full re-deploy of the Linux side onto the tablet (run after the tablet is
# back in Windows):
#   1. push the repaired rootfs image
#   2. rewrite the 10 GiB partition raw
#   3. put kernel+initrd on the ESP (GRUB never touches ext4 any more)
#   4. install the ESP-only grub.cfg
#   5. arm a one-shot boot into Linux (Windows stays the default)
set -euo pipefail

T=Administrator@192.168.2.187
SSH="ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
SCP="scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
W=/tmp/mipad2/work

echo "=== 1. pushing repaired rootfs.img (8.59 GB) ==="
time $SCP "$W/out/rootfs.img" "$T:C:/rootfs.img"
echo "pushed"

echo "=== 2. rewriting the linux partition ==="
$SCP "$W/rewrite-image.ps1" "$T:C:/Users/Administrator/rewrite-image.ps1"
timeout 900 $SSH "$T" 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\Users\Administrator\rewrite-image.ps1' 2>&1 | iconv -f GBK -t UTF-8 2>/dev/null | tail -20

echo "=== 3. kernel + initrd onto the ESP ==="
$SCP "$W/espboot/vmlinuz-6.8.0-149-generic" "$T:C:/Users/Administrator/vmlinuz-6.8.0-149-generic"
$SCP "$W/espboot/initrd.img-6.8.0-149-generic" "$T:C:/Users/Administrator/initrd.img-6.8.0-149-generic"
$SCP "$W/grub-esp.cfg" "$T:C:/Users/Administrator/grub-esp.cfg"

echo "=== 4. installing into the ESP ==="
timeout 300 $SSH "$T" 'powershell -NoProfile -Command "Copy-Item C:\\Users\\Administrator\\vmlinuz-6.8.0-149-generic X:\\boot\\vmlinuz-6.8.0-149-generic -Force; Copy-Item C:\\Users\\Administrator\\initrd.img-6.8.0-149-generic X:\\boot\\initrd.img-6.8.0-149-generic -Force; Copy-Item C:\\Users\\Administrator\\grub-esp.cfg X:\\EFI\\ubuntu\\grub.cfg -Force; Copy-Item C:\\Users\\Administrator\\grub-esp.cfg X:\\boot\\grub\\grub.cfg -Force; Get-ChildItem X:\\boot; Get-ChildItem X:\\EFI\\ubuntu; Get-FileHash X:\\EFI\\Microsoft\\Boot\\bootmgfw.efi -Algorithm SHA256"' 2>&1 | iconv -f GBK -t UTF-8 2>/dev/null | tail -20

echo "=== 5. arming one-shot boot ==="
timeout 120 $SSH "$T" "cmd /c bcdedit /bootsequence \"{e8a19f28-e050-11f1-983f-acc1ee611d9b}\"" 2>&1 | tail -3
timeout 120 $SSH "$T" "cmd /c bcdedit /enum {bootmgr}" 2>&1 | iconv -f GBK -t UTF-8 2>/dev/null | grep -i -A1 bootsequence | head -4

echo "=== DEPLOY_ARMED ==="
