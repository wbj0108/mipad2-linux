#!/bin/bash
# ============================================================
# 监听 macOS USB 总线, 一旦出现新设备立刻退出并报告
# 用于等待 Mi Pad 2 在 DNX Fastboot 模式下的枚举
# ============================================================
snap() {
  ioreg -p IOUSB -w0 -l 2>/dev/null | grep -E '"USB Product Name"|"idVendor"|"idProduct"' \
    | sed 's/.*= //' | tr -d '"' | paste - - - 2>/dev/null | sort -u
}

BASE="$(snap)"
echo "[$(date +%T)] 基线 USB 设备:"
echo "$BASE" | sed 's/^/    /'
echo "[$(date +%T)] 监听中... (平板枚举即刻退出)"
echo

for i in $(seq 1 900); do
  NOW="$(snap)"
  NEW="$(comm -13 <(echo "$BASE") <(echo "$NOW"))"
  if [ -n "$NEW" ]; then
    echo "[$(date +%T)] >>> 检测到新 USB 设备:"
    echo "$NEW" | sed 's/^/    /'
    echo
    echo "=== fastboot devices ==="
    fastboot devices -l 2>&1
    echo "=== fastboot getvar ==="
    fastboot getvar product 2>&1 | head -3
    fastboot getvar serialno 2>&1 | head -3
    exit 0
  fi
  # 顺带看看 fastboot 协议层是否已握手
  FB="$(fastboot devices 2>/dev/null)"
  if [ -n "$FB" ]; then
    echo "[$(date +%T)] >>> fastboot 设备出现:"
    echo "$FB"
    fastboot getvar product 2>&1 | head -3
    exit 0
  fi
  sleep 0.5
done
echo "[$(date +%T)] 超时: 15 分钟内无新设备枚举"
exit 1
