#!/bin/bash
# Build an installable Linux rootfs for the modded Mi Pad 2 (latte, x64 UEFI, 8GB/128GB).
# Runs inside an Ubuntu 24.04 docker container (privileged).
#
# Key constraints for THIS device:
#   * firmware = Byosoft MIPad-P4.X64, Secure Boot ON, db locked (0xC0000022)
#     -> only a Microsoft-signed first stage (Ubuntu shim) may run
#     -> kernel must be Canonical-signed, or signed by a CA we put in shim's MOK list
#   * community kernel 6.14.0 carries the FTSC0001/ATML1000 touchscreen IRQ quirk
#     (gpio 787) that upstream lacks -> touch needs that kernel
#
# Output: /out/rootfs.img  (ext4, label LINUXROOT)
set -euxo pipefail

OUT=/out
ROOT=/rootfs
KDEB=/kernels/k614.deb
export DEBIAN_FRONTEND=noninteractive

# the base image may carry its own (foreign) apt sources - force a fast mirror
rm -f /etc/apt/sources.list.d/*.sources /etc/apt/sources.list.d/*.list /etc/apt/sources.list
cat > /etc/apt/sources.list <<'EOF'
deb http://mirrors.aliyun.com/ubuntu/ noble main universe restricted multiverse
deb http://mirrors.aliyun.com/ubuntu/ noble-updates main universe restricted multiverse
EOF

apt-get update -qq
apt-get install -y -qq debootstrap ubuntu-keyring rsync sbsigntool xz-utils

# ---------------------------------------------------------------- 1. base system
debootstrap --variant=minbase --include=ca-certificates,curl,wget,gnupg noble "$ROOT" http://mirrors.aliyun.com/ubuntu/

mount --bind /dev "$ROOT/dev"
mount -t proc proc "$ROOT/proc"
mount -t sysfs sys "$ROOT/sys"
mount --bind /run "$ROOT/run"
# The container's own /etc/resolv.conf points at 192.168.65.7 (docker embedded
# DNS). That is fine WHILE BUILDING (chroot apt needs working DNS) but it must
# NOT survive into the image: on the tablet every name lookup would fail.
# Keep a copy for the build phase, overwrite with the real one at the end.
cp /etc/resolv.conf "$ROOT/etc/resolv.conf.build-time"

cat > "$ROOT/etc/apt/sources.list" <<'EOF'
deb http://mirrors.aliyun.com/ubuntu/ noble main universe restricted multiverse
deb http://mirrors.aliyun.com/ubuntu/ noble-updates main universe restricted multiverse
EOF

chroot "$ROOT" apt-get update -qq
chroot "$ROOT" apt-get install -y --no-install-recommends \
  linux-image-generic linux-headers-generic \
  linux-firmware openssh-server network-manager sudo \
  xfce4 xfce4-goodies lightdm lightdm-gtk-greeter xinit \
  policykit-1 systemd-sysv grub-efi-amd64 grub-efi-amd64-bin \
  mesa-utils vainfo libdrm-common pciutils usbutils lm-sensors \
  wireless-tools bluez wpasupplicant iw efibootmgr mokutil \
  fonts-noto-cjk fonts-dejavu-core python3 locales tzdata \
  xserver-xorg-input-libinput xserver-xorg-video-intel \
  initramfs-tools

# ------------------------------------------------- 2. community kernel 6.14.0
# unpack the deb by hand (its version string is plain "6.14.0", not the
# upstream-style 6.14.0-ge6fbd0997ea2-35, so dpkg -i would fail on deps)
mkdir -p /tmp/kdeb
if [ -f /kernels/data.tar.xz ]; then
  tar -xf /kernels/data.tar.xz -C "$ROOT"
else
  cd /tmp/kdeb
  ar x "$KDEB"
  tar -xf data.tar.* -C "$ROOT"
  cd /
fi
# The deb ships a real ./lib directory. On a merged-usr rootfs /lib is a symlink
# to usr/lib, and tar replaces that symlink with a real directory - which then
# hides the stock kernel modules living in /usr/lib/modules/<ver>.
if [ -d "$ROOT/lib" ] && [ ! -L "$ROOT/lib" ]; then
  echo "restoring merged-usr layout (deb tarball replaced /lib symlink)"
  mkdir -p "$ROOT/usr/lib/modules"
  if [ -d "$ROOT/lib/modules/6.14.0" ]; then
    mv "$ROOT/lib/modules/6.14.0" "$ROOT/usr/lib/modules/6.14.0"
  fi
  rm -rf "$ROOT/lib/modules"
  rmdir "$ROOT/lib" 2>/dev/null || true
  [ -e "$ROOT/lib" ] || ln -s usr/lib "$ROOT/lib"
fi
rm -rf /tmp/kdeb
[ -f "$ROOT/boot/vmlinuz-6.14.0" ] || { echo "FATAL: community kernel missing"; exit 1; }
chroot "$ROOT" depmod -a 6.14.0

# sign the community kernel with our CA so shim can verify it via MOK
install -d "$ROOT/boot/efi"
cp /ca/ca.key /ca/ca.crt /ca/ca.der /tmp/
sbsign --key /tmp/ca.key --cert /tmp/ca.crt --output "$ROOT/boot/vmlinuz-6.14.0.mok" \
       "$ROOT/boot/vmlinuz-6.14.0"
mv "$ROOT/boot/vmlinuz-6.14.0.mok" "$ROOT/boot/vmlinuz-6.14.0"
rm -f /tmp/ca.key /tmp/ca.crt /tmp/ca.der

# initramfs for both kernels - fail loudly if missing.
# Delete first: a stale initrd left over from the package install would
# otherwise satisfy the size check even if mkinitramfs produced nothing.
for k in $(ls "$ROOT/usr/lib/modules" "$ROOT/lib/modules" 2>/dev/null | sort -u); do
  [ -d "$ROOT/usr/lib/modules/$k" ] || [ -d "$ROOT/lib/modules/$k" ] || continue
  echo "building initramfs for $k"
  rm -f "$ROOT/boot/initrd.img-$k"
  chroot "$ROOT" update-initramfs -c -k "$k"
  [ -s "$ROOT/boot/initrd.img-$k" ] || { echo "FATAL: initrd $k missing"; exit 1; }
done

# ------------------------------------------------- 3. signed EFI first stage
# Ubuntu's shim (Microsoft-signed) + Canonical grub, straight from the ISO
cp /iso/EFI/boot/bootx64.efi "$ROOT/boot/efi/shimx64.efi"
cp /iso/EFI/boot/grubx64.efi  "$ROOT/boot/efi/grubx64.efi"
cp /iso/EFI/boot/mmx64.efi    "$ROOT/boot/efi/mmxx64.efi"

# ------------------------------------------------------ 4. base configuration
ROOT_UID=1000
mkdir -p "$ROOT/home/pluto"
chroot "$ROOT" useradd -m -u "$ROOT_UID" -s /bin/bash -G sudo pluto 2>/dev/null || true
chroot "$ROOT" passwd -l root >/dev/null 2>&1 || true
chroot "$ROOT" passwd -l pluto >/dev/null 2>&1 || true
install -d -m 700 "$ROOT/root/.ssh"
cp /root/.ssh/authorized_keys "$ROOT/root/.ssh/authorized_keys" 2>/dev/null || true
install -d -m 700 "$ROOT/home/pluto/.ssh"
cp /root/.ssh/authorized_keys "$ROOT/home/pluto/.ssh/authorized_keys" 2>/dev/null || true
chroot "$ROOT" chown -R pluto:pluto /home/pluto

echo mipad2 > "$ROOT/etc/hostname"
cat > "$ROOT/etc/fstab" <<'EOF'
LABEL=LINUXROOT / ext4 defaults,noatime,errors=remount-ro 0 1
EOF

mkdir -p "$ROOT/etc/ssh/sshd_config.d"
cat > "$ROOT/etc/ssh/sshd_config.d/10-local.conf" <<'EOF'
PermitRootLogin prohibit-password
PasswordAuthentication no
EOF

# allow root+pluto over the LAN, no password
systemd_enable() { chroot "$ROOT" systemctl enable "$1" >/dev/null 2>&1 || true; }
for u in ssh NetworkManager lightdm bluetooth systemd-timesyncd; do systemd_enable "$u"; done

# keep the touch IRQ quirk path working: community kernel is default
cat > "$ROOT/etc/default/grub" <<'EOF'
GRUB_DEFAULT=0
GRUB_TIMEOUT=5
GRUB_CMDLINE_LINUX_DEFAULT=""
GRUB_CMDLINE_LINUX="intel_iommu=igfx_off i915.modeset=1 i915.enable_guc=0 fbcon=rotate:1"
EOF

mkdir -p "$ROOT/etc/X11/xorg.conf.d"
cat > "$ROOT/etc/X11/xorg.conf.d/10-mipad2.conf" <<'EOF'
Section "Device"
  Identifier "IntelGraphics"
  Driver "modesetting"
  Option "AccelMethod" "glamor"
EndSection
EOF

# ------------------------------------------- 4b. desktop usability on device
# LightDM shows a login screen by default. On a tablet nobody types a password,
# so autologin into the XFCE session is mandatory for "it just works".
# /etc/lightdm/lightdm.conf does not exist in a fresh install -> LightDM falls
# back to its built-in defaults, which have NO autologin -> stuck at login.
cat > "$ROOT/etc/lightdm/lightdm.conf" <<'EOF'
[Seat:*]
user-session=xfce
autologin-user=pluto
autologin-user-timeout=0
autologin-delay=0
EOF
chmod 644 "$ROOT/etc/lightdm/lightdm.conf"

# on-screen keyboard: the tablet has no physical keyboard, so text input
# needs onboard.
# NOTE: this XFCE 4.18 build does NOT honour the XDG autostart directory
# (~/.config/autostart) - verified on the device: a marker .desktop placed
# there is never executed. The package's own /etc/xdg/autostart entry is
# also dead here (OnlyShowIn=Unity;MATE; + a GSettings AutostartCondition).
# The mechanism that DOES work is the XFCE session start script
# ~/.config/xfce4/xfce4-session/start, so onboard is started from there.
chroot "$ROOT" apt-get install -y --no-install-recommends onboard
install -d -m 700 "$ROOT/home/pluto/.config/xfce4/xfce4-session"
cat > "$ROOT/home/pluto/.config/xfce4/xfce4-session/start" <<'EOF'
#!/bin/sh
# XFCE 4.18 executes this script at session start (before the desktop is up).
# XDG autostart ( ~/.config/autostart ) is NOT honoured by this build, so the
# on-screen keyboard is started from here instead.
if [ -x /usr/bin/onboard ]; then
  ( sleep 5
    DISPLAY=:0 XAUTHORITY="$HOME/.Xauthority" \
    GTK_IM_MODULE=onboard QT_IM_MODULE=onboard \
    /usr/bin/onboard --not-show-in= >/tmp/onboard.log 2>&1 ) &
fi
EOF
chmod 755 "$ROOT/home/pluto/.config/xfce4/xfce4-session/start"

# XFCE session start script only runs for the autologged-in user, so also
# make sure the desktop itself is set up for a passwordless session
install -d -m 700 "$ROOT/home/pluto/.config/autostart"
cat > "$ROOT/home/pluto/.config/autostart/onboard.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Onboard
Comment=On-screen keyboard
Exec=onboard --not-show-in=
Icon=onboard
Terminal=false
X-GNOME-Autostart-enabled=true
NoDisplay=false
OnlyShowIn=XFCE;
EOF
chroot "$ROOT" chown -R pluto:pluto /home/pluto/.config

# the package's own autostart entry targets Unity/MATE and a GSettings
# condition, so it never fires under XFCE - retarget it
cat > "$ROOT/etc/xdg/autostart/onboard-autostart.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Onboard
Exec=onboard --not-show-in=
Icon=onboard
Terminal=false
X-GNOME-Autostart-enabled=true
NoDisplay=false
OnlyShowIn=XFCE;
EOF

# WiFi: autoconnect with unlimited retries. The tablet's only way back in is
# over the network, so it must reconnect by itself after every reboot.
# GOCLOUD = the home SSID; GOCLOUD-STATIC is a fallback profile that keeps
# 192.168.2.187 reachable even when the DHCP server is slow or absent.
install -d -m 755 "$ROOT/etc/NetworkManager/system-connections"
install -d -m 755 "$ROOT/etc/NetworkManager/conf.d"
cat > "$ROOT/etc/NetworkManager/conf.d/99-wifi-powersave.conf" <<'EOF'
[connection]
wifi.powersave = 2
EOF
cat > "$ROOT/etc/NetworkManager/system-connections/GOCLOUD.nmconnection" <<'EOF'
[connection]
id=GOCLOUD
uuid=a1b2c3d4-1111-4222-8333-444455556666
type=wifi
autoconnect=true
autoconnect-retries=0

[wifi]
ssid=GOCLOUD
mode=infrastructure
hidden=false

[wifi-security]
key-mgmt=wpa-psk
psk=wangbingjiong108

[ipv4]
method=auto
dns=192.168.2.1;223.5.5.5;114.114.114.114;
ignore-auto-dns=yes

[ipv6]
method=ignore
EOF
cat > "$ROOT/etc/NetworkManager/system-connections/GOCLOUD-STATIC.nmconnection" <<'EOF'
[connection]
id=GOCLOUD-STATIC
uuid=fafeb6af-6c0f-436c-9274-a3fe9830c5bd
type=wifi
interface-name=wlp1s0
autoconnect=true
autoconnect-retries=0
autoconnect-priority=-10

[wifi]
ssid=GOCLOUD
mode=infrastructure
hidden=false

[wifi-security]
key-mgmt=wpa-psk
psk=wangbingjiong108

[ipv4]
method=manual
address1=192.168.2.187/24
gateway=192.168.2.1
dns=192.168.2.1;223.5.5.5;114.114.114.114;

[ipv6]
method=ignore
EOF
chmod 600 "$ROOT/etc/NetworkManager/system-connections/"*.nmconnection

# the tablet resolves names through the home router; the build-time docker
# DNS (192.168.65.7) must not survive into the image
cat > "$ROOT/etc/resolv.conf" <<'EOF'
nameserver 192.168.2.1
nameserver 223.5.5.5
nameserver 114.114.114.114
options timeout:2 attempts:2
EOF
rm -f "$ROOT/etc/resolv.conf.build-time"

# ------------------------------------------------------------- 5. cleanup
apt-get clean
rm -rf "$ROOT/var/lib/apt/lists/"*
rm -rf "$ROOT/var/cache/"* "$ROOT/tmp/"*

umount "$ROOT/dev" "$ROOT/proc" "$ROOT/sys" "$ROOT/run"

# ---------------------------------------------------------- 6. ext4 image
mkdir -p "$OUT"
rm -f "$OUT/rootfs.img"
truncate -s 8G "$OUT/rootfs.img"
mkfs.ext4 -q -F -L LINUXROOT -d "$ROOT" "$OUT/rootfs.img"
e2fsck -f -p "$OUT/rootfs.img" || true
ls -la "$OUT/rootfs.img"

# ------------------------------------------- 7. verify the image we just built
# mkfs.ext4 -d copies the tree but silently drops whatever does not fit, and a
# tarball that ships a real ./lib can break the merged-usr layout. Both bugs
# produce an image that boots to a black screen, so check them here, not on
# the tablet.
V=/tmp/verify
rm -rf "$V"; mkdir -p "$V"
mount -o loop "$OUT/rootfs.img" "$V"
fail=0
[ "$(readlink "$V/lib")" = "usr/lib" ] || { echo "FATAL: /lib is not a symlink to usr/lib"; fail=1; }
for k in $(ls "$V/boot" | grep -E '^vmlinuz-[0-9]'); do
  ver=${k#vmlinuz-}
  [ -d "$V/lib/modules/$ver" ] || { echo "FATAL: no modules for $ver"; fail=1; }
  [ -s "$V/boot/initrd.img-$ver" ] || { echo "FATAL: no initrd for $ver"; fail=1; }
  n=$(find "$V/lib/modules/$ver" -name '*.ko*' | wc -l)
  echo "  $ver: $n modules, initrd $(stat -c %s "$V/boot/initrd.img-$ver" 2>/dev/null || echo MISSING) bytes"
  [ "$n" -gt 0 ] || fail=1
done
grep -q 'LABEL=LINUXROOT / ' "$V/etc/fstab" || { echo "FATAL: fstab root label wrong"; fail=1; }
# A stuck-at-login-screen tablet is the most likely field failure, and the
# docker-resolv.conf contamination that breaks DNS is invisible until you
# try to install a package. Assert both here, not on the device.
[ -f "$V/etc/lightdm/lightdm.conf" ] || { echo "FATAL: lightdm.conf missing (no autologin)"; fail=1; }
grep -q 'autologin-user=pluto' "$V/etc/lightdm/lightdm.conf" || { echo "FATAL: autologin not configured"; fail=1; }
grep -q '192.168.65.7' "$V/etc/resolv.conf" && { echo "FATAL: docker DNS leaked into resolv.conf"; fail=1; }
[ -x "$V/usr/bin/onboard" ] || { echo "FATAL: onboard missing"; fail=1; }
[ -f "$V/home/pluto/.config/autostart/onboard.desktop" ] || { echo "FATAL: onboard autostart missing"; fail=1; }
[ -x "$V/home/pluto/.config/xfce4/xfce4-session/start" ] || { echo "FATAL: xfce session start script missing"; fail=1; }
grep -q 'onboard' "$V/home/pluto/.config/xfce4/xfce4-session/start" || { echo "FATAL: start script does not start onboard"; fail=1; }
grep -q 'autoconnect=true' "$V/etc/NetworkManager/system-connections/GOCLOUD.nmconnection" || { echo "FATAL: wifi autoconnect missing"; fail=1; }
umount "$V"
[ "$fail" -eq 0 ] || { echo "BUILD_FAILED"; exit 1; }
echo "BUILD_OK"
