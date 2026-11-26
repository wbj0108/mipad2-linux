#!/bin/bash
# ============================================================
# 在 macOS 上制作 Mi Pad 2 (latte) 的 Xubuntu 24.04.4 启动 U 盘
#
#   1) dd 整个 ISO 到 U 盘        (U 盘拿到的是完整的 hybrid ISO)
#   2) dd 改造过的 ESP 到固定偏移  (注入 32 位 BOOTIA32.EFI)
#
# 为什么第二步要 dd 而不是挂载:
#   - macOS 27 上 msdosfs 内核扩展签名失效, mount_msdos 直接用不了
#   - ESP 是 FAT12, macOS 的 diskutil 也未必肯挂
#   - 偏移是固定的 (ISO 的 GPT: p2 = LBA 8583268), 直接写最稳
#
# 权限: 通过 osascript 弹系统授权框 (不需要把密码告诉我)
# ============================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
KIT="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO="$(cd "$KIT/../.." && pwd)"

ISO=""
for cand in "$KIT/iso/xubuntu-24.04.4-desktop-amd64.iso" \
            "$REPO/iso/xubuntu-24.04.4-desktop-amd64.iso"; do
  [ -f "$cand" ] && ISO="$cand" && break
done
[ -n "$ISO" ] || { echo "错误: 找不到 Xubuntu ISO"; exit 1; }

ESP_IMG="$KIT/iso/esp-patched.img"
ESP_LBA=8583268
ESP_OFFSET=$((ESP_LBA * 512))

if [ ! -f "$ESP_IMG" ]; then
  echo "ESP 补丁还没生成, 先跑: bash $SCRIPT_DIR/build-esp.sh"
  exit 1
fi

# ---------- 列出候选外接盘 ----------
echo "=== 当前磁盘 ==="
diskutil list | grep -E "^/dev/disk[0-9]+" || true
echo

MIN_SIZE=$(( 5 * 1024 * 1024 * 1024 ))   # ISO 是 4.4GB, U 盘至少得 5GB

CANDIDATES=()
# diskutil list 的标题行里已经标了类型: (internal, physical) / (external, physical) / (disk image) / (synthesized)
for line in $(diskutil list | grep -E "^/dev/disk[0-9]+ \(external, physical\)"); do
  d=$(echo "$line" | awk '{print $1}')
  info="$(diskutil info "$d" 2>/dev/null || true)"
  # 三重保险: 排除内置位置、排除镜像协议、排除小于 5GB
  if echo "$info" | grep -q "Device Location: *Internal"; then continue; fi
  if echo "$info" | grep -q "Protocol: *Disk Image"; then continue; fi
  bytes=$(echo "$info" | awk -F': *' '/^   Disk Size/{print $2}' | grep -oE '\([0-9]+ Bytes\)' | grep -oE '[0-9]+' || true)
  if [ -z "$bytes" ]; then continue; fi
  if [ "$bytes" -lt "$MIN_SIZE" ]; then continue; fi
  size="$(echo "$info" | awk -F': *' '/^   Disk Size/{print $2}')"
  bus="$(echo "$info" | awk -F': *' '/^   Protocol/{print $2}')"
  name="$(echo "$info" | awk -F': *' '/Device \/ Media Name/{print $2}')"
  CANDIDATES+=("$d|$size|$bus|$name")
  echo "  候选: $d  $size  $bus  $name"
done

if [ ${#CANDIDATES[@]} -eq 0 ]; then
  echo "错误: 没找到外接 U 盘。请插入 U 盘后重试。"
  exit 1
fi

echo
echo "请选择目标 U 盘 (序号):"
for i in "${!CANDIDATES[@]}"; do
  IFS='|' read -r d n s b <<< "${CANDIDATES[$i]}"
  echo "  [$((i+1))] $d  $s  $b  $n"
done
read -r -p "序号 (Ctrl-C 取消): " SEL
INDEX=$((SEL - 1))
if [ "$INDEX" -lt 0 ] || [ "$INDEX" -ge ${#CANDIDATES[@]} ]; then
  echo "无效选择"; exit 1
fi
IFS='|' read -r DISK DISKSIZE BUS USBNAME <<< "${CANDIDATES[$INDEX]}"
RAW="/dev/rdisk${DISK#/dev/disk}"

echo
echo "=========================================================="
echo "  目标设备 : $RAW   ($DISKSIZE, $BUS, $USBNAME)"
echo "  写入内容 : Xubuntu 24.04.4 (完整 hybrid ISO)"
echo "  该设备上的所有数据都会被抹掉！"
echo "=========================================================="
echo "该设备当前的分区 (将被全部覆盖):"
diskutil list "$DISK" 2>/dev/null | tail -n +2 | sed 's/^/    /'
echo
read -r -p "确认请输入 yes: " CONFIRM
[ "$CONFIRM" = "yes" ] || { echo "已取消"; exit 0; }

# ---------- 以 root 执行 ----------
as_root() {
  osascript -e "do shell script \"$1\" with administrator privileges" 2>&1 | grep -v "^$" || true
}

echo
echo "[1/4] 卸载 $DISK 上的所有卷..."
as_root "diskutil unmountDisk force $DISK" >/dev/null 2>&1 || true

echo "[2/4] 写入 ISO 到 $RAW (4.4GB, 需要几分钟)..."
as_root "dd if='$ISO' of='$RAW' bs=4m" || { echo "写入失败"; exit 1; }
as_root "sync"

echo "[3/4] 注入改造过的 ESP (32位 BOOTIA32.EFI) 到偏移 $ESP_OFFSET..."
as_root "dd if='$ESP_IMG' of='$RAW' bs=512 seek=$ESP_LBA conv=notrunc" || { echo "ESP 注入失败"; exit 1; }
as_root "sync"

echo "[4/4] 回读校验..."
as_root "dd if='$RAW' of='/tmp/esp-readback.img' bs=512 skip=$ESP_LBA count=$(( $(stat -f%z "$ESP_IMG") / 512 ))" >/dev/null
A=$(shasum -a 256 "$ESP_IMG" | awk '{print $1}')
B=$(shasum -a 256 /tmp/esp-readback.img | awk '{print $1}')
as_root "rm -f /tmp/esp-readback.img" >/dev/null 2>&1
if [ "$A" != "$B" ]; then
  echo "  校验不一致! 期望 $A 实得 $B"; exit 1
fi
echo "  ESP 校验通过: $A"

echo
echo "=========================================================="
echo " 启动 U 盘制作完成！"
echo
echo " 平板端操作:"
echo "   1. 平板接充电器 (别中途断电!)"
echo "   2. 关机 -> OTG Hub 接 Micro-USB 口 -> 插 U 盘 + USB 键盘"
echo "   3. 开机按 F2 (或 Esc) 进 UEFI 设置"
echo "   4. Security -> Secure Boot -> Disabled"
echo "   5. Boot 顺序把 USB 调到第一位"
echo "   6. Save & Exit -> 应出现 GRUB 菜单"
echo "=========================================================="
