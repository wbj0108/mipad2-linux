#!/bin/bash
# ============================================================
# Mi Pad 2 (latte) 路线 B —— fastboot 直刷恢复已知可用的 Xubuntu 24.04
#
# 依据: RECOVERY-6.14.0.md (本机 2026-08-05 已验证)
# 镜像: mipad2-boot-restore-6.14.0.img
#   SHA256 04c8cf754df2eb42aaad83794f3a4f291ae0ca019d71bde88a2c7f9194028799
#
# 作用: 修复被刷坏的 boot 分区 (mmcblk0p9), 回到最后一版可用系统
#       根分区 mmcblk0p13 (Xubuntu 24.04) 保持不动
# ============================================================
set -e

TOOLKIT="$HOME/projects/mipad2-linux/toolkit"
IMG="$TOOLKIT/mipad2-boot-restore-6.14.0.img"
EXPECT_SUM="04c8cf754df2eb42aaad83794f3a4f291ae0ca019d71bde88a2c7f9194028799"
EXPECT_SERIAL="A3P4E8A32A64"

echo "=== 0. 校验镜像 ==="
ACTUAL="$(shasum -a 256 "$IMG" | awk '{print $1}')"
if [ "$ACTUAL" != "$EXPECT_SUM" ]; then
  echo "!! 镜像校验失败: $ACTUAL"; exit 1
fi
echo "OK  $ACTUAL"

echo
echo "=== 1. 确认设备 ==="
fastboot devices -l
PROD="$(fastboot getvar product 2>&1 | tr -d '\r')"
SER="$(fastboot getvar serialno 2>&1 | tr -d '\r')"
echo "product : $PROD"
echo "serialno: $SER"

case "$PROD" in
  *latte*) echo "product 匹配 latte OK" ;;
  *) echo "!! product 不是 latte，中止"; exit 1 ;;
esac
if echo "$SER" | grep -q "$EXPECT_SERIAL"; then
  echo "serialno 匹配 $EXPECT_SERIAL OK"
else
  echo "!! serialno 不匹配 $EXPECT_SERIAL（可能是别的设备），中止"; exit 1
fi

echo
echo "=== 2. bootloader 状态 ==="
STATE="$(fastboot getvar device-state 2>&1 | tr -d '\r')"
UNLOCK="$(fastboot getvar unlocked 2>&1 | tr -d '\r')"
echo "device-state: $STATE"
echo "unlocked    : $UNLOCK"

echo
echo "=== 3. 刷入恢复镜像到 boot 分区 ==="
fastboot flash boot "$IMG"
echo "刷写完成"

echo
echo "=== 4. 重启 ==="
fastboot reboot
echo
echo "平板将启动 Xubuntu 24.04 桌面 (约 1-2 分钟自修复)。"
echo "启动后预期: WiFi wlp1s0 / 触摸正常 / OTG 主机模式可用 / SSH 已启用"
