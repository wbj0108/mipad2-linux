#!/bin/sh
# mipad2-kernel-keep.sh — 保留最近 N 个内核，清理旧的（释放根分区空间）
#
# 背景：根分区 /dev/mmcblk0p5 只有 10 GiB。每装一次内核更新会新增
#   /boot/{vmlinuz,initrd.img,System.map}   ~90 MiB
#   /usr/src/linux-headers-*                 ~157 MiB
#   /usr/lib/modules/*                       ~155 MiB
# 累计约 400 MiB/次，且旧内核不会被自动删除。保留当前 + 上一个，其余删除。
#
# 幂等：任何一步失败都跳过，不影响系统启动。绝不删除当前正在运行的内核。

set -u

KEEP="${KEEP:-2}"
DRY_RUN="${DRY_RUN:-0}"

log() { echo "[kernel-keep] $*"; }

# 当前运行的内核，必须永远保留
running="$(uname -r)"

# 候选：所有已安装的 linux-image-* 包版本
installed="$(dpkg-query -W -f='${Package} ${Version}\n' 'linux-image-[0-9]*' 2>/dev/null |
            awk '{print $2}' | sort -V)"
[ -n "$installed" ] || { log "no linux-image packages found"; exit 0; }

log "running=$running keep=$KEEP"
echo "$installed" | tr ' ' '\n' | grep -v '^$' | sort -V > /tmp/.mk_all
log "installed kernels:"; sed 's/^/  /' /tmp/.mk_all

# 从新到旧排序，保留前 KEEP 个 + 当前运行的
kept=""
n=0
for v in $(sort -Vr /tmp/.mk_all); do
    n=$((n + 1))
    if [ "$n" -le "$KEEP" ] || [ "$v" = "$running" ]; then
        kept="$kept $v"
    fi
done
log "keep set:$kept"

for v in $(sort -Vr /tmp/.mk_all); do
    case " $kept " in
        *" $v "*) continue ;;
    esac
    [ "$v" = "$running" ] && continue
    log "removing kernel $v"
    if [ "$DRY_RUN" = "1" ]; then continue; fi
    # 包名可能带 -generic 等后缀，用 dpkg 反查
    for p in $(dpkg-query -W -f='${Package} ${Version}\n' 'linux-image-[0-9]*' 2>/dev/null |
               awk -v vv="$v" '$2 == vv {print $1}'); do
        DEBIAN_FRONTEND=noninteractive apt-get -y -qq --purge remove "$p" >/dev/null 2>&1 ||
            log "  purge $p failed"
    done
    rm -rf "/usr/lib/modules/$v" 2>/dev/null && log "  removed /usr/lib/modules/$v"
    rm -f  "/boot/vmlinuz-$v" "/boot/initrd.img-$v" "/boot/System.map-$v" "/boot/config-$v" 2>/dev/null
    rm -rf "/usr/src/linux-headers-$v" 2>/dev/null && log "  removed /usr/src/linux-headers-$v"
done

# 清理包缓存与孤立依赖
if [ "$DRY_RUN" != "1" ]; then
    DEBIAN_FRONTEND=noninteractive apt-get -y -qq autoremove --purge >/dev/null 2>&1
    apt-get -y -qq clean >/dev/null 2>&1
fi

log "done; root free:"
df -h / | tail -1 | sed 's/^/  /'
