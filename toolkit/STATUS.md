# Mi Pad 2 → Xubuntu 24.04 · 进度总记录

> 最后更新: 2026-11-16
> 本文件是**跨会话接力**的唯一入口。看这里就知道"到哪了、下一步做什么、哪些坑踩过了"。

## 2026-11-16 会话中断：平板暂时无法开机

- ⚠️ 用户反馈平板当前“开不了机”，正在人工检查；SSH `192.168.2.187` 已不可达。
- ⛔ 本状态下不继续执行远程命令、重启、刷写或修改启动配置；等待平板恢复可操作后再排查。
- 最近一次已确认的 Linux 状态仍以本文件前文为准：声卡、扩容、引导文件和合盖处理均已写入；Windows 引导修复后的 UEFI/GRUB 仍需真机屏幕确认。

### 本次未部署到平板的工作

- 仓库新增 `rotation/mipad2-rotate.py`：重力自动旋转守护进程，包含校准、状态、开关、锁定和数学自检；尚未复制到平板，尚未校准或真机验证。
- 仓库新增 `rotation/mipad2-rotate.service` 与 `rotation/mipad2-rotate.conf.example`：尚未安装。
- `osk/mipad2-osk.py` 已增加按当前显示器几何尺寸把键盘放到底部的逻辑；已通过 Python 语法检查，尚未部署或真机验证。
- 仓库新增 `osk/mipad2-osk.desktop` 与 `osk/mipad2-osk.service`：尚未安装；OSK 的 GTK 界面、XTEST 注入、托盘和热键均尚未在当前系统完成实测。

### 恢复后建议顺序

1. 先确认 UEFI/GRUB 是否能显示、是否能进入 Linux；不要立即重刷。
2. 进入 Linux 后先检查 SSH、`systemctl --failed`、根分区和最近一次 `journalctl -b -1`。
3. 确认系统稳定后，再单独部署 OSK；最后做重力校准和自动旋转真机验证。

## 2026-11-16 扩容收尾验证（已全部通过）

- ✅ 磁盘现状：`/dev/mmcblk0p5` → `/` 9.8G（可用 4.9G，48%）、`/dev/mmcblk0p6` → `/data` 47G（可用 40G，17%）、`/data/swapfile` 4G swap 已挂（优先级 -2）。
- ✅ `/opt` 为符号链接 → `/data/opt`（`google` 452M + `kingsoft` 2.0G），Chrome/WPS 二进制走新盘。
- ✅ `fstab` 与实际标签一致：`LABEL=LINUXROOT`→p5、`LABEL=LINUXDATA`→p6、`/data/swapfile` swap；`findmnt --verify` 通过，`data.mount` 为 generated+active。
- ✅ 重启实测（约 40s 回到 SSH）：`data.mount` 自动挂载、swap 生效、4 个自建服务全部 `enabled+active`（`mipad2-audio-init` / `mipad2-charger-fix` / `led-charging-fix` / `evdev-rce`）、`systemctl --failed` 为空、声卡 `chtrt5659` 正常枚举、fcitx5 与 clipman 自启成功。
- ✅ 启动验证：重启后 `google-chrome` 从 `/data/opt/google/chrome/chrome` 正常起进程；`wps`/`et` 同理（`/opt/kingsoft/wps-office/office6/wpsoffice`）。
- ✅ 根分区读写实测：写 20MiB + 回读一致（22MB/s）；`/data` 写 50MiB + 回读一致（62MB/s）。
- ⚠️ 遗留（非阻塞）：`light-locker` 包已装但用户级 autostart 被置 `Hidden=true`，故锁屏程序实际未自启（XFCE 自带屏保仍在用）。

### 音频：一次假故障排查（`hw:0,0` 报"写入错误: 输入/输出错误"）

- ❌ 初判"FE write 返回 EIO、DSP 侧出错"——**这是误判**。
- ✅ 真实原因：测试用 `/usr/share/sounds/alsa/Front_Center.wav` 是**单声道**，而 `media-cpu-dai` 的 playback 只支持 `channels_min=channels_max=2`（上游 `sst-mfld-platform-pcm.c` 的 `sst_platform_dai` 固定立体声）。ALSA 报的是"频道计数不可用"，不是链路故障。
- ✅ 复验：改用 `speaker-test -D hw:0,0 -c 2 -r 48000 -t sine` → **exit=0**，dmesg 无 xrun/underrun/EIO；重启后再测同样 exit=0。
- 结论：`hw:0,0` 播放链路正常，**EIO 假警报已消除**，不需要改 FE 路由。

## 2026-11-16 根分区瘦身（10G 够不够 → 加固）

**结论：够用，但要堵住增长点。** 原状 `/` 9.8G 已用 4.4G(48%)，其中 `/usr` 4.0G 是系统本体动不了，真正能挤的是"未来增量"。已做以下加固：

| 措施 | 做法 | 收益 |
|---|---|---|
| apt 元数据外移 | `/etc/apt/apt.conf.d/99-data-apt.conf`：`Dir::State::lists`→`/data/apt/lists/`、`Dir::Cache`→`/data/apt/cache/` | 根分区 **-163M**（Ubuntu 索引），后续更新不再涨根分区 |
| apt 自动清理 | `/etc/apt/apt.conf.d/02periodic-autoclean.conf`：`AutocleanInterval=7`、`Update-Package-Lists=1` | 缓存自动清 |
| 字体外移 | `/usr/share/fonts` → 符号链接到 `/data/share/fonts` | 根分区 **-946M**（976 字体/113 中文字体，数量已验证一致） |
| 内核头外移 | `/usr/src/linux-headers-*` → 符号链接到 `/data/src/` | 根分区 **-156M**（`/lib/modules/*/build` 链仍然有效） |
| journald 封顶 | `/etc/systemd/journald.conf.d/99-mipad2-size.conf`：`SystemMaxUse=64M` | 上限 1G → 64M |
| 内核回收定时器 | `mipad2-kernel-keep.service` + `.timer`（每月 1 号），脚本 `scripts/mipad2-kernel-keep.sh` | 每次内核升级约 -400M（vmlinuz/initrd/System.map/headers/modules 旧版不自动删） |

**结果：`/` 从 4.4G 已用(48%) → 3.5G 已用(38%)，可用 4.9G → 5.9G。** `/data` 39G 空闲。

**注意**：`old-upgrades` 包在 aliyun 的 universe 索引里缺失（`grep -c "^Package: old-upgrades"` = 0），装不上，所以内核保留策略自己写了脚本实现，不依赖该包。

**遗留**：`/boot`（142M，含 6.8 与 6.14 两套内核）也在根分区上；6.14 社区内核无 i915/无触摸驱动，实际无用，占约 42M，可择机清理。

## 2026-11-16 Windows 引导修复

现象：GRUB 菜单选择 Windows 后报引导错误。

根因已确认：ESP 上 `/EFI/Microsoft/Boot/bootmgfw.efi` 被错误覆盖成了 `grubx64.efi`，两者 SHA-256 均为 `52b8b3503d3efabfac8793f07e1db5d22c51d90ebb5b6319962fab5d02f49956`。原 Windows Boot Manager 保存在 `bootmgfw.efi.win`，SHA-256 为 `b72672e854abe123b8b4e7f6103738a64de747c7e0793b9e11715379d0b1c39a`。

已修复：
- 恢复 `/EFI/Microsoft/Boot/bootmgfw.efi`，并保留被覆盖文件为 `bootmgfw.efi.grub-overwritten`。
- 同步 `/EFI/ubuntu/grub.cfg` 与 `/boot/grub/grub.cfg`。
- Windows 菜单项改为按 ESP GPT 分区 UUID `7818a170-218e-44eb-baed-76b88d6f262c` 定位后 chainload Microsoft Boot Manager，避免依赖当前 GRUB root。
- Linux 下已核对恢复文件、`/EFI/ubuntu/bootmgfw.efi`、`bootmgfw.efi.win` 三者哈希一致，且与 `grubx64.efi` 不同。

待真机验证：重启后从 GRUB 选择 `Windows 11`。不要删除 `bootmgfw.efi.grub-overwritten`，确认 Windows 能正常启动后再清理。

## 2026-11-16 合盖熄屏修复

现象：合盖时 XFCE 提示无锁屏软件、无法运行。

根因：`xfce4-power-manager` 持有 `handle-lid-switch`，其合盖动作配置为非零值，触发锁屏流程；`light-locker` 虽安装但用户自启动被隐藏，锁屏前端不可用。`systemd-logind` 实际运行时已是 `HandleLidSwitch*=ignore`，不是报错来源。

已修复：
- `/home/pluto/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-power-manager.xml` 的 `lid-action-on-ac` 与 `lid-action-on-battery` 均设为 `0`（Do nothing）。
- 由 `/etc/acpi/events/mipad2-lid` + `/usr/local/sbin/mipad2-lid-handler.sh` 独占处理合盖：close 执行 `xset dpms force off`，open 执行 `xset dpms force on`。
- 运行时 xfconf 值、磁盘 XML 均已核对为 0；手工调用 close/open 已验证 DPMS Monitor Off/On。
- `busctl` 核对 `systemd-logind` 三个 `HandleLidSwitch*` 均为 `ignore`。

待真机验证：合盖后不应再出现锁屏软件提示，屏幕应熄灭；打开后屏幕应恢复。

### 音频修复过程记录

1. **选择正确 DSP 栈**：Ubuntu 默认优先 SOF，CHT 平台实际应走 legacy SST；固定 `snd-intel-dspcfg` 为 `FLAG_SST`，保留 `fw_sst_22a8.bin`，禁用 SOF。
2. **恢复 machine driver**：ACPI `808622A8` 没有可用的 RT5659 machine match；新增 OOT `cht_bsw_rt5659`，复用 CHT RT5645 的 SST/DPCM 结构，codec 改为 `10EC5659 / rt5659-aif1`，SSP 改为 `ssp2-port`。
3. **处理 codec 上电**：RT5659 实际挂在 I2C 地址 `0x1b`，使能 GPIO 为 Linux GPIO 593（DSDT 的 RTK3 `GpioIo 0x51`）；启动脚本在加载 codec 前拉高 GPIO，并重新 bind codec。
4. **打通主播放 DPCM**：SST 平台的 `media1_in` 不会自动到 SSP2 BE；在 machine driver 中加入 `media1_in → codec_out0/codec_out1 → ssp2 Tx` 桥接，得到 `Audio Port → SSP2-Codec`。
5. **修复无声**：PCM 虽能启动，但 RT5659 默认关闭 `Stereo DAC MIXL/R DAC L1`、`SPO L/R MIX DAC L2`、`SPKVOL L/R`。启动脚本通过 `amixer` 幂等打开这些开关，使 DAC、Class-D、SPOL/SPOR DAPM 全部上电。
6. **验证**：`hw:0,0` 播放时 PCM 为 `RUNNING` 且 `hw_ptr` 推进，RT5659 模拟输出 widgets 全部 `On`，`aplay` 返回 `RC=0`。物理听音仍需用户确认。
7. **未完成分支**：`hw:0,1` Deep-Buffer 的 `media3_in` 在 SST platform DAPM 中没有可达 BE 路径；machine-driver 跨组件路由无效，已撤销，避免引入错误拓扑。

## 2026-11-16 音频：内核声卡已出现

- ✅ 强制 CHT 选择 legacy SST：Ubuntu `CONFIG_SND_INTEL_BYT_PREFER_SOF=y` 会让自动检测选无固件的 SOF；已重编 `snd-intel-dspcfg.ko`，将 CHT 的 `FLAG_SST_OR_SOF_BYT` 固定为 `FLAG_SST`。
- ✅ 远端已安装并 `depmod`；原模块保存在 `/lib/modules/6.8.0-149-generic/kernel/sound/hda/snd-intel-dspcfg.ko.zst.orig`。
- ✅ `fw_sst_22a8.bin.zst` 已存在；SOF 已 blacklist，配置持久化在 `/etc/modprobe.d/mipad2-audio.conf`。
- ✅ 实测 `/proc/asound/cards`：`chtrt5659`；`aplay -l` 有 `Audio` 与 `Deep-Buffer Audio` 两个播放设备。
- ✅ 自研 OOT machine driver `audio/cht_bsw_rt5659.c` 已编译、安装并挂上 `808622A8`；声卡为 `chtrt5659`。
- ✅ Audio Port DPCM 路径已打通：`Audio Port -> SSP2-Codec`，播放中 PCM 状态为 `RUNNING`、`hw_ptr` 持续推进，`aplay -D hw:0,0` 返回 `RC=0`。
- ✅ 找到无声根因：RT5659 的 `Stereo DAC MIXL/R DAC L1`、`SPO L/R MIX DAC L2`、`SPKVOL L/R` 默认全关，导致 DAC/SPK/SPOL/SPOR 不上电。打开后播放中 DAPM 已出现 `DAC1/DAC/SPK/SPKVOL/SPO/SPOL/SPOR` 全链路。
- ✅ 已写入 `/usr/local/sbin/mipad2-audio-init.sh` 并由 `mipad2-audio-init.service` enabled：GPIO 593、RT5659 绑定、legacy SST、扬声器 mixer 开关均幂等设置；服务重启 `status=0/SUCCESS`。
- ✅ 物理输出前的硬件证据已确认：播放中 PCM `RUNNING`/`hw_ptr` 推进；RT5659 DAPM 的 `DAC1/DAC/SPK/SPKVOL/SPO/SPOL/SPOR` 全部上电；主设备 `hw:0,0` 返回 `aplay RC=0`。仍需用户实际听音确认。
- ⚠️ `Deep-Buffer Audio` 仍提示 `no valid playback path`。尝试把 `media3_in` 接到 `codec_out0/1`、`ssp2 Tx` 以及 `Deepbuffer Playback` 均未改变平台 DAPM 图；已撤销这些无效路由，保留已验证的 `media1_in` 主播放桥。要修 Deep-Buffer，需修改 `snd-soc-sst-atom-hifi2-platform` 本身的 DAPM/组件路由或改用主 `hw:0,0`，不再继续污染 machine driver。




---

## 一句话现状

**2026-11-15 18:30 会话:平板已稳定运行 Xubuntu 24.04(kernel 6.8.0-149-generic),本次收尾任务已全部实现。**

- ✅ **充电修复(已验证)**:根因 = mainline bq25890 驱动默认 `input_current_limit=500000µA`,只够维持开机、不够充电池。写 `2000000` 后 `batt status=Charging`、`current_now=+1.1~1.35A`、`charge_now` 持续上升、容量 56→59%。持久化:`/usr/local/sbin/mipad2-charger-fix.sh` + `mipad2-charger-fix.service`(oneshot,幂等,≥1.5A 跳过),已 enable。
- ✅ **充电指示灯修复(实现完成,差物理确认)**:`platform::indicator` trigger → `bq25890-charger-0-online`(拔电即灭),`platform::charging` → `bq27520-0-charging-blink-full-solid`。持久化:`led-charging-fix.service`(enabled,幂等)。
- ✅ **触屏长按→右键(合成测试通过,服务已装,差真机手感)**:evdev-rce 编译版 + 3 处补丁(见下),`/usr/local/bin/evdev-rce` + `evdev-rce.service`(root,白名单只监听 `FTSC1000:00 2808:509C`,LONG_CLICK_INTERVAL=800/FUZZ=80),当前 active (running),X 里已出现 `Simulated Right Button` slave pointer (id=18)。
- ✅ **软件全部装好**:Chrome 157.0.8103.78 / WPS 12.1.2.29183(/usr/bin/wps et) / **113 个中文字体**(含 16 个 msyh%2Fsimsun%2Fsimhei 等) / fcitx5 5.1.7+拼音 5.1.3(运行中,autostart + .xprofile 5 个 IM env 已配)。
- ✅ **合盖/熄屏修复**：安装 `light-locker` + `dbus-x11`，解决“无锁屏软件”；电源键设为熄屏；安装并启用 `acpid`，`/usr/local/sbin/mipad2-lid-handler.sh` 在 LID close/open 时执行 `xset dpms force off/on`；`systemd-logind` 已设置 `HandleLidSwitch*=ignore`，避免 Cherry Trail 挂起。
- ✅ **电池百分比已核实**：`bq27520-0` 提供 `CAPACITY=100`，`upower` 显示 `percentage=100%`，旧的“燃料计冲突待修”记录已过时。

**下一步(需要用户动手)**:① 拔充电器看指示灯灭 ② 真机长按触屏验证右键位置 ③ 实测 Chrome/WPS/中文输入法 → 全过即可收工。

### 触屏长按→右键的关键补丁(踩坑记录)

原始 evdev-right-click-emulation 靠 `BTN_TOUCH` arm,且假坐标先于按键到达;FTSC1000 是纯 MT 设备(**无 BTN_TOUCH**,KEY=0x400),协议 B 事件顺序是 `SLOT→TRACKING_ID→POS_X/Y→SYN`,若在 TRACKING_ID 时用旧坐标做 `pressed_pos`,长按必被 fuzz 判为"手指移动"而拒绝右键。
补丁(TODO 同步到 repo):`find_evdev` 放宽为 `BTN_TOUCH || ABS_MT_POSITION_X`;state 增 mt_slot/mt_tracking_id + **press_frame_pending**(TRACKING_ID arm 后,用本帧后续坐标覆盖 pressed_pos,SYN 帧末清除);uinput 设备声明 BTN_LEFT/MIDDLE(libinput 才认可点击),只发 BTN_RIGHT。
合成测试(假设备 FAKE-FTSC-TEST,白名单模式)实测 `RIGHT_PRESS→RIGHT_RELEASE→PASS`。
已知关注点:event4(同名 UNKNOWN)不满足监听(白名单精确匹配已排除),真机若右键双发再处理。

---

## 上次会话遗留(2026-11-15 02:00 收工时的状态,已过时)


## 2026-11-15 会话(路线 C:eMMC 直装,真机首次引导)

### 已完成

| 步骤 | 结果 |
|------|------|
| D: 数据备份 | 453 文件 / 9,460,361,691 字节,5 个抽样 sha256 全 OK,暂存已清理 |
| 分区重建 | 删 D: → diskpart 建 55.87 GiB NTFS(D:) + **10 GiB Linux 分区(p5, GPT type 已打)** |
| rootfs 写入 | `mkfs.ext4` 镜像 8 GiB raw 写入 p5(offset 114,317,852,672),fsck 干净 |
| EFI 链 | `\EFI\ubuntu\{shimx64,grubx64,mmx64}.efi` + `grub.cfg` 装到 ESP(X:, 300 MiB) |
| BCD 启动项 | `{e8a19f28-e050-11f1-983f-acc1ee611d9b}`(bootapp),Windows 仍是默认项 |
| 首次引导 | `bcdedit /bootsequence` 一次性进 Linux → **GRUB 层报错**,平板随后失联 |

### 两个根因(都已修)

1. **deb 的 tar 包把 merged-usr 布局拆了** → 6.8 的 6475 个模块(i915 / brcmfmac / goodix_ts)全被埋在 `/usr/lib/modules/6.8.0-149-generic`,而内核只认 `/lib/modules/…` → 起来了也**没显卡没网卡**。
   根因:`k614.deb` 里带一个真的 `./lib` 目录,tar 解包时把 `/lib → usr/lib` 这个符号链接替换成了真目录。
   修:镜像里 `mv lib/modules/6.14.0 → usr/lib/modules/` + `rmdir lib` + `ln -s usr/lib lib`;`build-rootfs.sh` 也加了同样的修复 + 装机后自检(模块目录/ initrd / 布局 / fstab 任一不对就 BUILD_FAILED)。

2. **GRUB 去读 ext4 根分区不可靠** → 改成**内核和 initrd 都放 ESP**,GRUB 只读 FAT:
   `search --no-floppy --file /boot/vmlinuz-6.8.0-149-generic --set=root`,root 由内核自己按 `root=LABEL=LINUXROOT` 找,GRUB 全程不碰 ext4。

### 关键结论:6.14 社区内核不能当日常系统

`config-6.14.0` 里**根本没有 DRM/i915**,模块包只有 23 个 .ko(无显卡、无触摸驱动)→ 只能当无头 SSH 机器用。
**6.8 官方内核才是可用的那个**:i915 ✓ brcmfmac ✓ goodix_ts ✓ hid-multitouch(内建)✓。

### 纠正一处旧结论

STATUS 旧版写"Mi Pad 2 UEFI 是 32 位 ia32" —— **不对**。固件串是 `MIPAD-P4.X64`,平板跑的是 GPT+EFI 引导的 x64 Windows 11,ia32-only UEFI 装不了 x64 Windows。旧的 ia32 GRUB 方案可以不用再考虑。

### 下一步(平板回到 Windows 后一条命令)

```bash
bash /tmp/mipad2/work/deploy2.sh    # 推镜像(8.59 GB)→ 重写 p5 → 内核/initrd 上 ESP → 装新 grub.cfg → 一次性引导
```

### 第二轮部署(01:47-02:00,已执行完毕)

修好镜像后重跑 `deploy2.sh`,**全部步骤成功**:

| 步骤 | 结果 |
|------|------|
| 推送 rootfs.img | 8,589,934,592 B,4m46s(≈30 MB/s),sha256 `53e224d2…6ae35` |
| 重写 p5 | 186s @ 44.1 MB/s,`ext4 superblock magic OK (0xEF53)` ✓ |
| 内核/initrd 上 ESP | `X:\boot\vmlinuz-6.8.0-149-generic` (15,108,488) + `initrd.img-…` (65,738,721) ✓ |
| 新 grub.cfg | `X:\EFI\ubuntu\grub.cfg` + `X:\boot\grub\grub.cfg` (944 B,ESP-only 版) ✓ |
| 一次性引导 | `bcdedit /set {bootmgr} bootsequence {e8a19f28-…}` → "操作成功完成" ✓ |
| 重启 | 一次性项**被消费并自动复位**(`bcdedit /enum {bootmgr}` 已无 bootsequence 行) |

**结果:平板又回到了 Windows**(SSH `Administrator@192.168.2.187` 通、`pluto` 公钥被拒),**没有卡在 GRUB 菜单、没有砖**。
BCD 项本身完好:`path \EFI\ubuntu\shimx64.efi`,`description Ubuntu (mipad2)`,文件都在 ESP 上。

**未解开的疑点**:一次性引导确实触发过,但最终启动项是 Windows。可能的原因(都需要屏幕照片才能区分):
1. `shimx64.efi → grubx64.efi` 没能被 WBM 拉起(路径/设备定位问题),WBM 回落到 `{current}`(=Windows);
2. GRUB 起来了但 `search --file /boot/vmlinuz-…` 没命中(GRUB 的 fat 模块可能没编进镜像,早前 strings 检查报过 "fat MISSING",但那个检测是假阴性——Ubuntu 自己能从同一个 ESP 引导,说明 fat 在),menuentry 失败后 GRUB 没有 fallback 机制,理应停在菜单而不是回 Windows;
3. GRUB 菜单 8 秒超时后默认项(0 = Linux)失败,GRUB 反复重试但 WBM 有超时/回退机制把机器交还给 Windows。

**下次开工先做的事**:平板开机 → 拍屏幕(GRUB 菜单 or 报错)→ 必要时把 `set timeout=8` 改大、`set default=0` 保持,再重挂一次性引导。

### 遗留待查项
- ~~**D: 盘内容未复核**~~ → **已复核**:D: = 454 文件 / 9,460,361,703 字节,与备份记录(453 / 9,460,361,691)一致,多出的 1 个文件是我们自己放进 D: 的 `efi` 目录产物 ✓
- 平板当前在 Windows 正常运行,WiFi 掉线/待机导致 SSH 断过两次,属正常现象,不是故障。

---

## 2026-11-15 凌晨:0xc000007b 根因 = Secure Boot

用户拍到 Windows 启动管理器报错:**`文件:\EFI\ubuntu\shimx64.efi 状态:0xc000007b`**(无法加载应用程序或操作系统,所需文件丢失或包含错误)。
这台 Windows 启动项本来就是"一次性引导"用的,报错后回落 Windows —— **所以"回落 Windows"不是 GRUB 的锅,是固件拒载了 shim**。

### 取证(平板在 Windows 侧实测)

| 检查项 | 实测 | 结论 |
|--------|------|------|
| ESP 上 `shimx64.efi` sha256 | `6fe6e1bc…50b` = ISO 原件 | 文件**没坏** ✓ |
| `shimx64.efi` PE 头 | PE32+(`magic 0x020B`),machine `0x8664` | 合法 x64 映像 ✓ |
| `grubx64.efi` PE 头 | machine `0x8664` | ✓ |
| **`X:\EFI\Microsoft\Boot\bootmgfw.efi`** | machine `0x8664`,**平板正常经它启动 Windows** | **固件完全能加载 x64 PE,位宽不是问题** ✓ |
| `Confirm-SecureBootUEFI` | **True** | **Secure Boot 开启** ✗ |

→ 平板固件的信任库(db)里只有 Windows 证书链,**不认 Ubuntu shim 用的第三方 CA** → 固件按"不受信任映像"拒载 → `0xc000007b`。
(第一次那个"GRUB 报错"其实是同一个 WBM 报错,当时误判成了 GRUB 层。)

### 快boot 兜底路线**已失效**(重要)

Windows 装机后 eMMC 已被改成纯 GPT(只有 5 个分区):`p1 ESP 300 MiB / p2 MSR 128 MiB / p3 C: / p4 D: / p5 Linux 10 GiB`。
**Android 那套 13 分区布局(含 `boot` 分区)没了** → `fastboot flash boot` / `fastboot flash userdata` 已经没有目标分区 → **README 里"已验证走通"的 fastboot 路线现在用不了**(除非重做分区表,代价是毁掉 Windows)。
⇒ **唯一可行的路:关掉 Secure Boot**。

### 已就位的准备

- BCD 项 `{e8a19f28-e050-11f1-983f-acc1ee611d9b}` 的 path 改成 **`\EFI\ubuntu\grubx64.efi`**(绕开 shim,顺带不再弹 MOK 注册)
- ESP 上的 `grub.cfg` 换成 v2 版:**去掉 `splash`**(报错直接显示在屏上)+ `console=tty0` + **`netconsole=192.168.2.100:9999`**
- Mac 侧 `netconsole.py` 在 UDP 9999 收内核日志,`watch-boot.sh` 每 15 秒探测平板(SSH as `pluto` = 进 Linux 了)
- 一次性引导已重新武装 ✓(退出 setup 后会直接进 Linux)

### 备份手段

固件自带 **`EFI Internal Shell`**(BCD 固件项 `{c917b3b8-c9ec-11ef-9814-806e6f6e6963}`)—— 万一 GRUB 配置坏了,可以从 shell 里手动 `fs0:\EFI\ubuntu\grubx64.efi` ✓。
(注意:Secure Boot 开着时 shell 加载非信任映像同样会被拒,shell 不能绕过签名检查。)

### 下一步

**用户在平板上操作**:关机 → 按 **F2**(或 **Esc + 电源**)进 UEFI 设置 → **Secure Boot → Disabled** → Save & Exit → 平板直接进 Linux,Mac 侧 netconsole 会同时抓日志。

### 可复现的产物(已入库)

| 文件 | 说明 |
|------|------|
| `flash-kit/scripts/build-rootfs.sh` | 构建 Xubuntu 24.04 rootfs(内含 merged-usr 修复 + 装机自检) |
| `flash-kit/scripts/deploy-linux-to-emmc.sh` | 推镜像 → 重写 p5 → 内核/initrd 上 ESP → 装 grub.cfg → 一次性引导 |
| `flash-kit/scripts/carve-linux-partition.ps1` | diskpart 切 10 GiB p5 |
| `flash-kit/esp/grub.cfg` | ESP-only 版 GRUB 配置(GRUB 只读 FAT,不碰 ext4) |
| `flash-kit/esp/deploy2-run.log` | 第二轮部署完整日志 |
| `flash-kit/esp/rootfs.img.sha256` | 镜像校验和 |

镜像本体 8.59 GB 不入库,留在 `/tmp/mipad2/work/out/rootfs.img`(sha256 `53e224d2ffff2827d2a11c314a86cf0bd2999cb81dc1129cdaba526389c6ae35`)。
**注意**:`/tmp` 会被系统清理 —— 重要产物请复制到 `/Users/wangbj/projects/mipad2-linux/` 下再重启。

---

## 两条路线

| 路线 | 做法 | 现状 |
|------|------|------|
| **A · U 盘安装** | dd 官方 Xubuntu ISO → U 盘，UEFI 从 USB 起 live 环境，装到 eMMC | 介质脚本全部就绪，**等 U 盘** |
| **B · fastboot 直刷** | fastboot 刷定制内核/恢复镜像到 eMMC | 镜像都在仓库，`scripts/flash-route-b.sh` 可用，**等平板接线** |

平板 2026-08-05 已验证跑过 Linux（见下方硬件矩阵），所以这不是从零开始。

---

## 2026-11-14 会话产出

### 新增物料

| 路径 | 说明 | 校验 |
|------|------|------|
| `flash-kit/iso/esp-patched.img` | 改造后的 ESP（FAT12 5MiB），内含 32 位 `BOOTIA32.EFI` | 注入文件 sha256 `ac8ff29666bc03d0babdbe838aee11de30abedc1dea88fdb26ab5edae0772cb8` ✅ 与源一致 |
| `flash-kit/scripts/build-esp.sh` | 从 ISO 抽 ESP → 删 x64 文件 → 注入 32 位引导器 → 校验。**已跑通** | — |
| `flash-kit/scripts/make-usb-macos.sh` | macOS 版制作启动盘（重写）。设备探测**已验证**；dd 环节待 U 盘 | — |
| `scripts/takeover-and-record.sh` | 平板跑起 Xubuntu 后的 SSH 接管 + 录屏配置 | — |
| `scripts/flash-route-b.sh` | 路线 B：fastboot 直刷 `mipad2-boot-restore-6.14.0.img` | 镜像 sha256 `04c8cf754df2eb42aaad83794f3a4f291ae0ca019d71bde88a2c7f9194028799` |
| `scripts/watch-usb.sh` | macOS USB 总线监听，等平板枚举 | — |

ISO 实体在仓库外：`~/projects/mipad2-linux/iso/xubuntu-24.04.4-desktop-amd64.iso`
sha256 `fc2e995bb05c41ea19f1dbfd91f6deea7b2aed7a83b9934d98fc9d9cac527d97`
（与 `flash-kit/iso/SHA256SUMS` 中官方值**逐字节相同**）

---

## 已验证的技术事实

### ISO 内部结构（hybrid MBR + GPT，2048 字节 ISO9660 扇区）

| 分区 | LBA 范围 | 大小 | 内容 |
|------|----------|------|------|
| p1 | 64 – 8583267 | 4191 MiB | ISO9660 live 文件系统 |
| **p2** | **8583268 – 8593427** | **5 MiB** | **ESP / FAT12** ← 32 位引导器放这 |
| p3 | 8593428 – 8594027 | 0.3 MiB | Gap |

ESP 偏移 = `8583268 × 512` = **4394633216** 字节（写 U 盘时用这个定位，不用猜 s1/s2）

ESP（FAT12，卷标 `ESP`，`mkfs.fat` 造）原始内容：
`/EFI/BOOT/{bootx64.efi 966,664 · grubx64.efi 2,328,456 · mmx64.efi 856,280}`，空闲 **1,007,616** 字节

ISO9660 内：`/EFI/BOOT/` 只有 3 个 64 位 efi；`/boot/grub/` 有 `GRUB.CFG`(585B)、`I386_PC/`、`X86_64_EFI/`（**无 i386-efi 模块目录，但不影响**）

live 配置 `/boot/grub/grub.cfg` 内容只引用 `/casper/vmlinuz` + `/casper/initrd`，**平台无关** → ia32 GRUB 可直接用

### 踩过的三个坑（照抄方案会失败的地方）

1. **ESP 空间不够**
   原方案"把 `bootia32.efi` 放进 `/EFI/BOOT/`"在原盘上必然失败：空闲 1,007,616 < `BOOTIA32.EFI` 的 1,851,392。
   → 删 `mmx64.efi`（MOK manager，关 Secure Boot 用不到）+ `grubx64.efi`，保留 `bootx64.efi` 后备，余 2,342,912 字节。

2. **macOS 27 挂不了 FAT**
   `msdosfs` 内核扩展签名失效，`mount_msdos` 报 `msdos filesystem is not available (71)`；`mount_msdos -i` 也不支持。
   → 放弃挂载，改固定偏移 dd（ESP 位置恒定），全程不碰 macOS 的 FAT 驱动。写完回读校验 sha256。

3. **`sudo` 无免密 → 改用 `osascript` 提权**
   `osascript -e 'do shell script "..." with administrator privileges'` 会弹系统授权框，用户输密码即可，不需要把密码交给脚本。

### 权限/设备识别备忘

- `diskutil info` 的字段名（中文 locale）：`Device Location: Internal`、`Protocol: USB / Disk Image`、`Device / Media Name`
- `diskutil list` 标题行已标类型：`(internal, physical)` / `(external, physical)` / `(disk image)` / `(synthesized)` → 用它过滤最省事
- 内置盘排除三重保险：非 `external, physical` + 非 `Device Location: Internal` + 非 `Protocol: Disk Image` + 容量 ≥ 5GB

---

## 下次接着做（按顺序）

### ① 准备 U 盘

- 插一个 **≥8GB、可清空** 的 U 盘到 Mac
- 跑：`bash ~/projects/mipad2-linux/toolkit/flash-kit/scripts/make-usb-macos.sh`
- 会弹一次系统密码框 → 输入 `yes` 确认 → 写 4.4GB ISO + 注入 ESP（约 5 分钟）→ 自动回读校验
- 脚本会自动排除内置盘和镜像，只列外接物理盘，**选之前看清容量和名字**（本机常驻两个外接盘：`H1` 500GB、`PSSD T7` 1TB，别选错）

### ② 平板端接线

- **必须接充电器**（刷机时电池会掉）
- OTG Hub → Micro-USB 口 → U 盘 + **USB 键盘**（装系统前蓝牙不可用，必须有线键盘）
- 进 fastboot 最快方式：**关机 → 按住 音量上 + 音量下 + 电源**（不必先开 MIUI）
- Mac 侧监听：`bash scripts/watch-usb.sh`（或 `watch-usb2.sh`，落日志版）

### ③ 平板上启动 U 盘

1. 开机按 **F2**（或 Esc）进 UEFI
2. `Security → Secure Boot → Disabled`
3. `Boot` 顺序把 USB 调到第一位
4. `Save & Exit` → 应出现 GRUB 菜单 → 选 "Try or Install Xubuntu"

### ④ 安装后固化引导

安装程序最后会弹"安装失败"——**正常**，因为它要装 64 位 GRUB 而平板只有 32 位 UEFI。
用 U 盘 GRUB 命令行手动引导 eMMC：

```
set root=(hd1,gpt2)
linux /boot/vmlinuz-*-generic root=/dev/mmcblk0p2 intel_iommu=igfx_off
initrd /boot/initrd.img-*-generic
boot
```

进系统后：

```bash
sudo apt install -y grub-efi-ia32-bin
sudo grub-install --efi-directory=/boot/efi --target=i386-efi --removable
sudo update-grub
sudo bash flash-kit/scripts/post-install.sh
```

### ⑤ 如果选路线 B

先确认 bootloader 状态：**当前是 `verified`（`unlocked: no`）**，刷未签名的 Linux 镜像会被拒。
→ 先 `fastboot oem unlock`（**会清空数据**，反正安装也要擦 eMMC，时机上正好），再 `bash scripts/flash-route-b.sh`。

---

## 已知风险 / 未决

- **真机从未验证**：所有结论来自静态分析（ISO 结构、GRUB 镜像、ESP 布局）。GRUB 菜单出不来的话，进命令行手敲 `search --file /casper/vmlinuz` 定位 live 分区
- **`bootia32.efi` 内嵌的外层配置没能反编译**（memdisk 是压缩的，xz 流定位失败），但**不需要**：ISO 与项目原始镜像 sha256 逐字节相同 ⇒ 内嵌的 `search --fs-uuid` 必然匹配
- Mi Pad 2 UEFI 确定为 **32 位 (ia32)**，因此 `bootx64.efi` 在本机是死文件，留着只作后备
- `make-usb-macos.sh` 的 dd 环节**未跑过**（无 U 盘），只有探测逻辑验证过
- 平板 2026-09-27 已刷回官方 MIUI 9.6.2.0（Linux 触屏/蓝牙/休眠不满足日常使用），所以走 Linux 路线的动机要重新确认

---

## 硬件支持矩阵（2026-08-05 平板实测跑 Linux 的结果）

| 组件 | 状态 | 备注 |
|------|------|------|
| 触屏 (FocalTech FTSC0001) | ✅ | 内核 GPIO 直通修复 (INT33FF:03 pin 0x4D) |
| 屏幕 (1536×2048 → 2048×1536 横屏) | ✅ | xrandr + xinput 坐标映射 |
| WiFi (BCM4356) | ✅ | brcmfmac 固件 |
| 3D 加速 (i915 Cherryview) | ✅ | `iommu=igfx_off` 内核参数 |
| 音量键 | ✅ | gpio-keys |
| 重力传感器 | ✅ | iio-sensor-proxy |
| USB Gadget (RNDIS) | ✅ | configfs udev 规则 |
| 屏幕键盘 (onboard) | ✅ | GtkStatusIcon 托盘 |
| 电池百分比 | 🔧 | BQ27520 燃料计 I2C 冲突待修 |
| 蓝牙 (BCM4356A2) | ❌ | 内核 6.1+ brcmfmac 固件兼容性问题 |
| 摄像头 (OV5693 / T4KA3) | ❌ | Intel ISP 主线无驱动 |
| 休眠/挂起 | ❌ | Cherry Trail S0ix 不稳定，已禁用 |

电池实测（device-report）：97%，USB 供电充电中，bq2589x 健康。

---

## 相关文档

- [`README.md`](README.md) — 工具包总览 + 硬件矩阵
- [`flash-kit/README.md`](flash-kit/README.md) — 刷机完整步骤
- [`BOOTLOADER-VERIFIED.md`](BOOTLOADER-VERIFIED.md) — bootloader 三状态与 `fastboot oem verified/unlock`
- [`RECOVERY-6.14.0.md`](RECOVERY-6.14.0.md) — 2026-08-05 验证过的可用系统
- [`miui-restore/README.md`](miui-restore/README.md) — 刷回官方 MIUI 的方案
- `device-report/` — 16 项硬件诊断原始数据
