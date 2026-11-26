#!/bin/bash
# ============================================================
# 平板启动 Xubuntu 后的远程接管 + 屏幕录像配置
# 前提: 已能 SSH 到平板 (恢复镜像已启用 ssh, 账号 pluto)
# ============================================================
set -e

HOST="${1:-}"
USER="${2:-pluto}"
PASS="${3:-}"

if [ -z "$HOST" ]; then
  echo "用法: $0 <平板IP> [用户] [密码]"
  echo "提示: 恢复镜像文档记录的历史地址是 192.168.1.10, 当前 WiFi 网段可能是 192.168.2.x"
  exit 1
fi

SSH="ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=8"

echo "=== 1. 连通性 ==="
if [ -n "$PASS" ]; then
  SSH="$SSH"; command -v sshpass >/dev/null && SSH="sshpass -p '$PASS' $SSH"
fi
$SSH "$USER@$HOST" 'echo "SSH OK"; uname -a; echo "--- 分区 ---"; lsblk 2>/dev/null | head -20 || cat /proc/partitions' || {
  echo "!! SSH 不通"; exit 1; }

echo
echo "=== 2. 硬件状态自检 ==="
$SSH "$USER@$HOST" '
  echo "[内存]";   grep MemTotal /proc/meminfo
  echo "[根分区]"; df -h / | tail -1
  echo "[WiFi]";   ip -br link 2>/dev/null | grep -E "wl|wlan" || echo "  无无线接口"
  echo "[触摸]";   ls /dev/input/ | tr "\n" " "; echo
  echo "[模块]";   ls /lib/modules/ 2>/dev/null
  echo "[显示]";   cat /sys/class/drm/card0/../status 2>/dev/null || dmesg | grep -i drm | tail -3
'

echo
echo "=== 3. 装录屏工具 (ffmpeg) ==="
$SSH "$USER@$HOST" 'sudo apt-get update -qq && sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq ffmpeg && ffmpeg -version | head -1'

echo
echo "=== 4. 配好录屏脚本 (在平板本机执行, 不依赖 Mac) ==="
$SSH "$USER@$HOST" 'cat > ~/record-tablet.sh <<"EOF"
#!/bin/bash
# 平板本机录屏: 优先 x11grab (需 DISPLAY), 退回 kmsgrab
OUT="${1:-/home/$USER/tablet-$(date +%Y%m%d-%H%M%S).mp4}"
DISP="${DISPLAY:-:0}"
if ffmpeg -f x11grab -video_size $(xrandr | grep "\*" | awk "{print \$3}") -i "$DISP" \
     -f lavfi -i anullsrc -shortest -c:v libx264 -preset veryfast -pix_fmt yuv420p "$OUT" 2>/dev/null; then
  echo "录制完成: $OUT"
else
  echo "x11grab 不可用, 改用 kmsgrab"
  ffmpeg -f kmsgrab -i /dev/dri/card0 -c:v libx264 -preset veryfast -pix_fmt yuv420p "$OUT" && echo "录制完成: $OUT"
fi
EOF
chmod +x ~/record-tablet.sh && echo "已写入 ~/record-tablet.sh"'

echo
echo "=== 5. 远程开录 (后台, Ctrl-C 结束) ==="
echo "在平板桌面终端执行:  ~/record-tablet.sh"
echo "或从 Mac 远程触发:  $SSH $USER@$HOST 'nohup ~/record-tablet.sh >/tmp/rec.log 2>&1 & echo started'"
echo "拉回 Mac:  scp $USER@$HOST:~/tablet-*.mp4 ./"
