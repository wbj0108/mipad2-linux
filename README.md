# Mi Pad 2 (latte) → Linux 移植素材

把小米平板 2（latte，Cherry Trail）从 Android/MIUI 移植到 Xubuntu 24.04 LTS 的完整工具包、脚本与过程记录。

> 详细的进度与踩坑记录见 [`toolkit/STATUS.md`](toolkit/STATUS.md)（跨会话接力入口），总体说明见 [`toolkit/README.md`](toolkit/README.md)。

## 目录

| 路径 | 内容 |
|---|---|
| `toolkit/` | 刷机工具包：ESP/GRUB 配置、部署脚本、音频与输入驱动源码、屏幕键盘、自动旋转、设备报告 |
| `toolkit/device-report/` | 设备硬件诊断报告（显示、触摸、音频、电池、传感器、USB、CPU、内存等） |
| `toolkit/flash-kit/` | 刷机与部署脚本、ESP 引导配置、固件 |
| `toolkit/scripts/` | 部署后配置：合盖/旋转、apt 外移、journald 封顶、内核保留定时器等 |
| `toolkit/audio/` | Cherry Trail 声卡（rt5659 / cht_bsw）驱动与初始化脚本 |
| `toolkit/evdev-rce/` | uinput/evdev 输入注入工具与服务 |
| `toolkit/osk/` | 屏幕键盘（GTK + XTEST） |
| `toolkit/rotation/` | 重力自动旋转守护进程 |
| `toolkit/*.img` | 打包好的 Android boot.img 引导镜像（修复版、恢复版、自动修复版） |
| `toolkit/mipad2-touchscreen-irq-fix.patch` | 触屏 IRQ 内核修复补丁（ACPI GPIO quirk） |
| `kernel/` | 6.14 内核 deb 包（image / headers） |

## 硬件支持概览

| 组件 | 状态 |
|---|---|
| 触屏 (FocalTech FTSC0001) | ✅ 内核 GPIO 直通修复 |
| 显示 2048×1536 横屏 | ✅ |
| WiFi (BCM4356) | ✅ |
| 3D (i915 Cherryview) | ✅ `iommu=igfx_off` |
| 电池百分比 | 🔧 BQ27520 I2C 冲突待修 |
| 蓝牙 (BCM4356A2) | ❌ 固件兼容性问题 |
| 摄像头 | ❌ 主线无 Intel ISP 驱动 |
| 休眠/挂起 | ❌ Cherry Trail S0ix 不稳定，已禁用 |

## 注意

- 本仓库公开，仅供个人学习与折腾参考，刷机有变砖风险，请自行评估。
- `.img` / `.deb` 等二进制产物体积较大，`git clone` 请使用 `--depth 1`。
- 刷写前务必阅读 `toolkit/STATUS.md` 中「已验证事实」与「遗留待查项」，避免重复踩坑。
