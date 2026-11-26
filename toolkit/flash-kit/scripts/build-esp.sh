#!/bin/bash
# ============================================================
# 从 Xubuntu ISO 里抽出 5MiB 的 ESP (FAT12) 分区, 注入 32 位 UEFI 引导器
# 产出: flash-kit/iso/esp-patched.img
#
# 背景: Mi Pad 2 的 UEFI 是 32 位 (ia32) 的, 而 Ubuntu ISO 自带的
#       EFI/BOOT/{BOOTX64,GRUBX64,MMX64}.EFI 全是 64 位, 平板认不出。
#       所以要放一个 32 位的 BOOTIA32.EFI 进去。
#
# 空间账: ESP 只有 5MiB, 自带 3 个 x64 文件占 4,151,400 字节,
#         只剩 1,007,616 字节 —— 装不下 1,851,392 字节的 BOOTIA32.EFI。
#         所以删掉 mmx64.efi (MOK manager, 关了 Secure Boot 用不到)
#         和 grubx64.efi (64 位 grub), 保留 bootx64.efi 作后备。
#
# 依赖: mtools (brew install mtools)
# ============================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
KIT="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO="$(cd "$KIT/../.." && pwd)"

# ISO 可能放在仓库根的 iso/ 或 kit 的 iso/
ISO=""
for cand in "$KIT/iso/xubuntu-24.04.4-desktop-amd64.iso" \
            "$REPO/iso/xubuntu-24.04.4-desktop-amd64.iso"; do
  [ -f "$cand" ] && ISO="$cand" && break
done
[ -n "$ISO" ] || { echo "错误: 找不到 Xubuntu ISO"; exit 1; }

BOOTIA32="$KIT/utils/bootia32.efi"
[ -f "$BOOTIA32" ] || { echo "错误: 找不到 $BOOTIA32"; exit 1; }

OUT="$KIT/iso/esp-patched.img"
mkdir -p "$KIT/iso"

command -v mcopy >/dev/null || { echo "错误: 需要 mtools (brew install mtools)"; exit 1; }

# ESP 在 ISO 里的位置 (由 GPT 解析得出, 见 README):
#   p2 = ESP/FAT32, LBA 8583268 .. 8593427  (5 MiB)
ESP_LBA=8583268
ESP_SECTORS=$((8593427 - 8583268 + 1))
ESP_OFF=$((ESP_LBA * 512))
ESP_SIZE=$((ESP_SECTORS * 512))

echo "ISO      : $ISO"
echo "ESP 位置 : LBA $ESP_LBA, 偏移 $ESP_OFF, 大小 $ESP_SIZE 字节"
echo

echo "[1/4] 抽取 ESP 分区..."
dd if="$ISO" of="/tmp/esp-extract.img" bs=512 skip=$ESP_LBA count=$ESP_SECTORS 2>/dev/null

echo "[2/4] 删除 64 位引导文件 (腾空间)..."
cp /tmp/esp-extract.img "$OUT"
export MTOOLS_SKIP_CHECK=1
mdel -i "$OUT" ::/EFI/BOOT/MMX64.EFI  || echo "  (mmx64.efi 不存在, 跳过)"
mdel -i "$OUT" ::/EFI/BOOT/GRUBX64.EFI || echo "  (grubx64.efi 不存在, 跳过)"

echo "[3/4] 注入 BOOTIA32.EFI..."
mcopy -i "$OUT" "$BOOTIA32" ::/EFI/BOOT/BOOTIA32.EFI

echo "[4/4] 校验..."
mcopy -i "$OUT" ::/EFI/BOOT/BOOTIA32.EFI /tmp/esp-verify.efi
A=$(shasum -a 256 "$BOOTIA32" | awk '{print $1}')
B=$(shasum -a 256 /tmp/esp-verify.efi | awk '{print $1}')
rm -f /tmp/esp-verify.efi /tmp/esp-extract.img
if [ "$A" != "$B" ]; then
  echo "错误: 注入后校验不一致 ($A != $B)"; exit 1
fi
echo "  校验通过: $A"
echo
echo "=== 改造后的 ESP ==="
mdir -i "$OUT" ::/EFI/BOOT
echo
echo "产出: $OUT"
