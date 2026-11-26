#!/usr/bin/env python3
"""Mi Pad 2 重力感应自动旋转。

原理
----
平板的面板原生方向是竖屏 (1536x2048)，X 默认 `--rotate normal`。
用户把机器横过来时，需要把画面绕面板法线旋转 90/180/270 度，
并同步告诉 libinput 触摸转多少度，否则触点会错位。

加速度计 iio:device2 (accel_3d) 给出 **机身坐标系** 下的重力方向。
把它换算到 **屏幕坐标系** 需要两个基准向量：

* ``down``   —— 竖屏正握时重力方向（屏幕下方）在机身上的向量
* ``normal`` —— 屏幕正面法线在机身上的向量（屏幕朝上平放时重力取反即可）

这两个向量由 ``--calibrate`` 现场采集，之后：

* ``gu = g·up``, ``gr = g·right`` 是重力在屏幕平面内的分量
* ``theta = atan2(-gr, -gu)`` = 机身顺时针旋转角（0/90/180/270）
* 画面需要反向旋转 ``-theta``，即 content_cw = (-theta) mod 360

对应关系（已实机验证）::

    content_cw =   0 -> xrandr --rotate normal  , libinput 角度   0
    content_cw =  90 -> xrandr --rotate right   , libinput 角度  90
    content_cw = 180 -> xrandr --rotate inverted, libinput 角度 180
    content_cw = 270 -> xrandr --rotate left    , libinput 角度 270

用法::

    mipad2-rotate.py --calibrate        # 采集两个基准向量（需手动摆姿势）
    mipad2-rotate.py --status           # 打印当前判定
    mipad2-rotate.py --on / --off       # 开关自动旋转
    mipad2-rotate.py --lock / --unlock  # 临时冻结当前方向
    mipad2-rotate.py --selftest         # 纯数学自检（不碰硬件）
"""

from __future__ import annotations

import argparse
import json
import math
import os
import re
import subprocess
import sys
import time

CONF_PATH = "/etc/mipad2-rotate.conf"
LOG_TAG = "mipad2-rotate"


# --------------------------------------------------------------------------- #
# 小工具
# --------------------------------------------------------------------------- #
def log(msg: str) -> None:
    print("[%s] %s" % (LOG_TAG, msg), flush=True)


def load_conf() -> dict:
    try:
        with open(CONF_PATH) as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return {}


def save_conf(conf: dict) -> None:
    tmp = CONF_PATH + ".tmp"
    with open(tmp, "w") as fh:
        json.dump(conf, fh, indent=2)
        fh.write("\n")
    os.replace(tmp, CONF_PATH)


def norm(v):
    n = math.sqrt(sum(c * c for c in v))
    if n < 1e-9:
        return (0.0, 0.0, 0.0)
    return (v[0] / n, v[1] / n, v[2] / n)


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def rot_axis(v, axis, deg):
    """绕 axis 旋转 deg 度（右手定则）。"""
    t = math.radians(deg)
    c, s = math.cos(t), math.sin(t)
    return (
        v[0] * c + cross(axis, v)[0] * s + axis[0] * dot(axis, v) * (1 - c),
        v[1] * c + cross(axis, v)[1] * s + axis[1] * dot(axis, v) * (1 - c),
        v[2] * c + cross(axis, v)[2] * s + axis[2] * dot(axis, v) * (1 - c),
    )


# --------------------------------------------------------------------------- #
# 加速度计
# --------------------------------------------------------------------------- #
class Accel:
    """iio accel_3d 读取器。"""

    def __init__(self):
        self.dir = None
        for base in sorted(os.listdir("/sys/bus/iio/devices")):
            if not base.startswith("iio:device"):
                continue
            path = "/sys/bus/iio/devices/" + base
            try:
                with open(os.path.join(path, "name")) as fh:
                    if fh.read().strip() != "accel_3d":
                        continue
            except OSError:
                continue
            self.dir = path
            break
        if self.dir is None:
            raise RuntimeError("找不到 iio accel_3d 设备")
        self.scale = self._read_scale()

    def _read_scale(self):
        for name in ("in_accel_scale",):
            try:
                with open(os.path.join(self.dir, name)) as fh:
                    return float(fh.read().strip())
            except OSError:
                pass
        return 1.0

    def _raw(self, axis):
        path = os.path.join(self.dir, "in_accel_%s_raw" % axis)
        with open(path) as fh:
            return float(fh.read().strip())

    def read(self):
        """返回 m/s^2 量级的重力向量（机身坐标系）。"""
        return (self._raw("x") * self.scale,
                self._raw("y") * self.scale,
                self._raw("z") * self.scale)


# --------------------------------------------------------------------------- #
# 屏幕 / 触摸
# --------------------------------------------------------------------------- #
def xrandr_output():
    out = subprocess.run(["xrandr", "--query"], capture_output=True, text=True).stdout
    best = None
    for line in out.splitlines():
        m = re.match(r"^(\S+) connected (primary )?(\d+)x(\d+)", line)
        if m:
            name = m.group(1)
            if name.startswith(("VIRTUAL", "HDMI", "DP-", "eDP")):
                continue
            if m.group(2) or best is None:
                best = name
            if m.group(2):
                break
    return best


def touch_device():
    """找到触摸屏的 xinput id。"""
    out = subprocess.run(["xinput", "list", "--name-only"], capture_output=True, text=True).stdout
    for name in out.splitlines():
        name = name.strip()
        if not name:
            continue
        if "FTSC" in name or "touch" in name.lower() or "Touch" in name:
            return name
    # 兜底：找带 libinput 校准矩阵的设备
    out = subprocess.run(["xinput", "list"], capture_output=True, text=True).stdout
    for line in out.splitlines():
        if "FTSC" in line:
            m = re.search(r"id=(\d+)", line)
            if m:
                return m.group(1)
    return None


def set_touch_angle(angle: int) -> bool:
    dev = touch_device()
    if dev is None:
        return False
    r = subprocess.run(["xinput", "set-prop", dev, "233", str(angle)],
                       capture_output=True, text=True)
    if r.returncode != 0:
        log("设置触摸角度失败: %s" % (r.stderr or r.stdout).strip())
        return False
    return True


def set_rotation(content_cw: int) -> bool:
    out = xrandr_output()
    if out is None:
        return False
    name = {0: "normal", 90: "right", 180: "inverted", 270: "left"}[content_cw]
    r = subprocess.run(["xrandr", "--output", out, "--rotate", name],
                       capture_output=True, text=True)
    if r.returncode != 0:
        log("设置旋转失败: %s" % (r.stderr or r.stdout).strip())
        return False
    return True


# --------------------------------------------------------------------------- #
# 姿态判定
# --------------------------------------------------------------------------- #
def screen_basis(conf):
    """由校准数据构造屏幕坐标系（up / right / normal）。"""
    down = norm(tuple(conf["down"]))
    normal = norm(tuple(conf["normal"]))
    up = (-down[0], -down[1], -down[2])
    right = cross(up, normal)
    if dot(right, right) < 1e-6:
        raise RuntimeError("校准向量退化：down 与 normal 平行")
    right = norm(right)
    return up, right, normal


def device_rotation_cw(g, up, right):
    """机身相对竖屏的顺时针旋转角（0/90/180/270 附近的连续值）。"""
    gu = dot(g, up)
    gr = dot(g, right)
    if abs(gu) < 1e-6 and abs(gr) < 1e-6:
        return None
    theta = math.degrees(math.atan2(-gr, -gu))
    return theta


def quantize(theta):
    """把连续角吸附到最近的 90 度。"""
    q = int(round(theta / 90.0)) % 4
    return q * 90


def content_rotation(theta):
    """机身顺时针转 theta 度 -> 画面需要顺时针转 -theta 度。"""
    return (-int(round(theta))) % 360


# --------------------------------------------------------------------------- #
# 校准
# --------------------------------------------------------------------------- #
def calibrate(accel: Accel, conf: dict) -> int:
    print("=== Mi Pad 2 自动旋转校准 ===")
    print("需要两个姿势，请按提示操作。")
    print()

    print("[1/2] 把平板 **竖着正握**（像平时看书那样，长边竖直，屏幕朝你），")
    print("      放稳后按回车……")
    input()
    g = accel.read()
    down = norm(g)
    print("      采集到重力 %s" % ("(%.3f, %.3f, %.3f)" % g))
    if abs(down[2]) > 0.9 and abs(down[0]) < 0.5:
        print("      警告：重力几乎沿着 z 轴，看起来机器是平躺的。")
    print()

    print("[2/2] 把平板 **屏幕朝上平放在桌面**（不要斜放），按回车……")
    input()
    g = accel.read()
    normal = norm((-g[0], -g[1], -g[2]))
    print("      采集到重力 %s" % ("(%.3f, %.3f, %.3f)" % g))
    print()

    # 校准自洽性：竖屏正握时重力应与屏幕法线大致垂直
    if abs(dot(down, normal)) > 0.35:
        print("警告：两个姿势的重力方向夹角太小（%.2f），校准可能摆错了。"
              % math.degrees(math.acos(min(1.0, abs(dot(down, normal))))))

    conf["down"] = list(down)
    conf["normal"] = list(normal)
    conf["calibrated_at"] = time.strftime("%Y-%m-%d %H:%M:%S")
    save_conf(conf)
    print("已写入 %s" % CONF_PATH)
    up, right, n = screen_basis(conf)
    print("屏幕坐标系: up=%s right=%s normal=%s"
          % (tuple(round(x, 3) for x in up),
             tuple(round(x, 3) for x in right),
             tuple(round(x, 3) for x in n)))
    return 0


# --------------------------------------------------------------------------- #
# 自检（纯数学）
# --------------------------------------------------------------------------- #
def selftest() -> int:
    """用合成数据验证姿态判定与旋转映射。"""
    up = (0.0, 1.0, 0.0)
    right = (1.0, 0.0, 0.0)
    normal = (0.0, 0.0, 1.0)
    down = (0.0, -1.0, 0.0)

    ok = True
    print("=== 姿态判定自检 ===")
    for theta_cw in (0, 90, 180, 270):
        # 机身绕屏幕法线顺时针转 theta_cw -> 重力在机身系里的方向
        g = rot_axis(down, normal, -theta_cw)
        theta = device_rotation_cw(g, up, right)
        cw = content_rotation(theta)
        expect = (-theta_cw) % 360
        good = abs(((cw - expect + 180) % 360) - 180) < 1
        ok &= good
        print("  机身顺时针 %3d 度 -> 判定 %7.2f -> 画面顺时针 %3d 度  %s"
              % (theta_cw, theta, cw, "OK" if good else "FAIL"))

    print("=== 旋转映射 ===")
    for cw, xrandr_name, angle in ((0, "normal", 0), (90, "right", 90),
                                   (180, "inverted", 180), (270, "left", 270)):
        print("  content_cw=%3d -> xrandr --rotate %-8s , libinput 角度 %3d"
              % (cw, xrandr_name, angle))

    print("=== 采样噪声自检 ===")
    # 在 0 度姿态上加 +-0.6 m/s^2 噪声，判定应仍在 0 度附近
    for noise in (-0.6, -0.3, 0.0, 0.3, 0.6):
        g = (noise, -9.8 + 0.1, 0.0)
        theta = device_rotation_cw(g, up, right)
        q = quantize(theta)
        good = q == 0
        ok &= good
        print("  噪声 %+0.1f -> theta %+6.2f -> 量化 %3d  %s"
              % (noise, theta, q, "OK" if good else "FAIL"))

    print("结果: %s" % ("全部通过" if ok else "存在失败"))
    return 0 if ok else 1


# --------------------------------------------------------------------------- #
# 主循环
# --------------------------------------------------------------------------- #
def run_daemon(conf: dict) -> int:
    if not conf.get("down") or not conf.get("normal"):
        log("尚未校准（缺少 down/normal），请先运行 --calibrate")
        return 2
    up, right, normal = screen_basis(conf)

    accel = Accel()
    log("加速度计: %s (scale=%g)" % (accel.dir, accel.scale))

    enabled = bool(conf.get("enabled", True))
    locked = bool(conf.get("locked", False))
    current = int(conf.get("current", 0)) % 360
    pending = None
    pending_since = 0.0
    settle = float(conf.get("settle_seconds", 1.2))
    flat_thresh = float(conf.get("flat_threshold", 0.72))

    log("启动: enabled=%s locked=%s current=%d" % (enabled, locked, current))

    while True:
        try:
            g = accel.read()
        except OSError as exc:
            log("读取加速度失败: %s" % exc)
            time.sleep(1.0)
            continue

        mag = math.sqrt(dot(g, g))
        gn = dot(g, normal) / (mag or 1.0)

        theta = device_rotation_cw(g, up, right)
        if theta is None:
            time.sleep(0.2)
            continue

        if abs(gn) > flat_thresh:
            # 机器基本平躺：绕法线的朝向不可靠，保持当前方向
            if pending is not None:
                pending = None
            time.sleep(0.2)
            continue

        cw = content_rotation(theta)

        if not enabled or locked:
            time.sleep(0.4)
            continue

        if cw != current:
            if pending != cw:
                pending = cw
                pending_since = time.monotonic()
                log("候选方向 %d 度 (theta=%.1f)，等待稳定" % (cw, theta))
            elif time.monotonic() - pending_since >= settle:
                if set_rotation(cw):
                    set_touch_angle(cw)
                    current = cw
                    conf["current"] = cw
                    save_conf(conf)
                    log("已切换到画面顺时针 %d 度" % cw)
                pending = None
        else:
            pending = None

        time.sleep(0.25)


# --------------------------------------------------------------------------- #
def main() -> int:
    ap = argparse.ArgumentParser(description="Mi Pad 2 重力感应自动旋转")
    ap.add_argument("--calibrate", action="store_true", help="采集校准数据")
    ap.add_argument("--status", action="store_true", help="打印当前状态")
    ap.add_argument("--on", action="store_true", help="启用自动旋转")
    ap.add_argument("--off", action="store_true", help="停用自动旋转")
    ap.add_argument("--lock", action="store_true", help="冻结当前方向")
    ap.add_argument("--unlock", action="store_true", help="解除冻结")
    ap.add_argument("--selftest", action="store_true", help="数学自检")
    ap.add_argument("--daemon", action="store_true", help="以前台方式运行守护")
    args = ap.parse_args()

    conf = load_conf()

    if args.selftest:
        return selftest()

    if args.calibrate:
        return calibrate(Accel(), conf)

    if args.on:
        conf["enabled"] = True
        save_conf(conf)
        log("自动旋转已启用")
        return 0
    if args.off:
        conf["enabled"] = False
        save_conf(conf)
        log("自动旋转已停用")
        return 0
    if args.lock:
        conf["locked"] = True
        save_conf(conf)
        log("已冻结当前方向")
        return 0
    if args.unlock:
        conf["locked"] = False
        save_conf(conf)
        log("已解除冻结")
        return 0

    if args.status:
        accel = Accel()
        g = accel.read()
        print("配置: %s" % CONF_PATH)
        print("  enabled=%s locked=%s current=%s"
              % (conf.get("enabled"), conf.get("locked"), conf.get("current")))
        print("重力: (%.3f, %.3f, %.3f)" % g)
        if conf.get("down") and conf.get("normal"):
            up, right, normal = screen_basis(conf)
            mag = math.sqrt(dot(g, g)) or 1.0
            theta = device_rotation_cw(g, up, right)
            print("theta=%.2f 度 -> 画面应顺时针 %d 度"
                  % (theta, content_rotation(theta)))
            print("平躺程度 |g·normal|=%.2f" % abs(dot(g, normal) / mag))
        else:
            print("尚未校准")
        return 0

    if args.daemon:
        return run_daemon(conf)

    ap.print_help()
    return 0


if __name__ == "__main__":
    sys.exit(main())
