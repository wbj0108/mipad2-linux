#!/bin/bash
# Apply the "it boots but sits at the login screen" fix to a running Mi Pad 2
# Linux install, over SSH.
#
# Run from the Mac:
#   ssh -i ~/.ssh/id_ed25519 pluto@192.168.2.187 'bash -s' < fix-in-linux.sh
#
# Three independent root causes are repaired:
#
#  1. /etc/lightdm/lightdm.conf does not exist on a fresh install.
#     LightDM then uses built-in defaults, which have NO autologin -> the
#     tablet stops at the login screen and nobody can type a password
#     (there is no physical keyboard). Fixed by writing an explicit
#     autologin config.
#
#  2. /etc/resolv.conf points at 192.168.65.7 - the DOCKER embedded DNS.
#     That address only exists inside a docker build container; on the tablet
#     every name lookup fails, so apt hangs, NetworkManager never gets a
#     resolver and the machine looks "offline" even with a valid IP.
#
#  3. WiFi autoconnect was not guaranteed, so a reboot could leave the
#     tablet unreachable - and the only way back in is over the network.
#     Fixed with autoconnect + unlimited retries + a static fallback
#     profile on the same SSID.
#
# Plus: onboard (on-screen keyboard) is installed and wired into the XFCE
# session start script, because this XFCE build ignores ~/.config/autostart.
#
# Sudo password is taken from $1 or the MIPAD2_SUDO_PASS environment
# variable; it defaults to "mipad2".
set -euo pipefail

SUDO_PASS="${1:-${MIPAD2_SUDO_PASS:-mipad2}}"
# NOTE: `sudo -S` reads the password from stdin. Piping the password into
# sudo and then letting the command read stdin (tee, cat) makes the command
# consume the PASSWORD LINE instead of the intended payload - that is how
# /etc/resolv.conf ended up containing the single word "mipad2".
# Always write payloads to a temp file and move them into place instead.
SUDO() { printf '%s\n' "$SUDO_PASS" | sudo -S -p "" "$@"; }
install_file() { # install_file <src> <dst> <mode>
  local src="$1" dst="$2" mode="$3"
  SUDO install -m "$mode" "$src" "$dst"
}

echo "=== 1. lightdm autologin ==="
tmp=$(mktemp)
cat > "$tmp" <<'EOF'
[Seat:*]
user-session=xfce
autologin-user=pluto
autologin-user-timeout=0
autologin-delay=0
EOF
install_file "$tmp" /etc/lightdm/lightdm.conf 644
rm -f "$tmp"
SUDO usermod -aG autologin pluto 2>/dev/null || true
cat /etc/lightdm/lightdm.conf

echo "=== 2. resolv.conf (was pointing at the docker DNS) ==="
tmp=$(mktemp)
cat > "$tmp" <<'EOF'
nameserver 192.168.2.1
nameserver 223.5.5.5
nameserver 114.114.114.114
options timeout:2 attempts:2
EOF
install_file "$tmp" /etc/resolv.conf 644
rm -f "$tmp"
cat /etc/resolv.conf
getent hosts mirrors.aliyun.com >/dev/null && echo "  DNS_OK" || echo "  DNS still failing - check the router"

echo "=== 3. wifi autoconnect + static fallback ==="
SUDO mkdir -p /etc/NetworkManager/conf.d
SUDO sh -c 'printf "[connection]\nwifi.powersave = 2\n" > /etc/NetworkManager/conf.d/99-wifi-powersave.conf'
if ! nmcli -t -f NAME con show | grep -qx GOCLOUD-STATIC; then
  SUDO nmcli con add type wifi ifname wlp1s0 con-name GOCLOUD-STATIC ssid GOCLOUD >/dev/null
  SUDO nmcli con mod GOCLOUD-STATIC wifi-sec.key-mgmt wpa-psk \
      wifi-sec.psk "wangbingjiong108" ipv4.method manual \
      ipv4.addresses 192.168.2.187/24 ipv4.gateway 192.168.2.1 \
      ipv4.dns "192.168.2.1 223.5.5.5" connection.autoconnect yes \
      connection.autoconnect-retries 0 connection.autoconnect-priority -10 >/dev/null
fi
SUDO nmcli con mod GOCLOUD connection.autoconnect yes connection.autoconnect-retries 0 \
     ipv4.dns "192.168.2.1 223.5.5.5 114.114.114.114" ipv4.ignore-auto-dns yes \
     ipv6.method ignore >/dev/null

echo "=== 4. onboard on-screen keyboard ==="
if ! command -v onboard >/dev/null 2>&1; then
  SUDO env DEBIAN_FRONTEND=noninteractive apt-get update -qq
  SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y onboard
fi
# XFCE 4.18 ignores ~/.config/autostart, so the session start script is the
# mechanism that actually fires.
mkdir -p "$HOME/.config/xfce4/xfce4-session"
cat > "$HOME/.config/xfce4/xfce4-session/start" <<'EOF'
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
chmod 755 "$HOME/.config/xfce4/xfce4-session/start"
mkdir -p "$HOME/.config/autostart"
cat > "$HOME/.config/autostart/onboard.desktop" <<'EOF'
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
# the package entry targets Unity/MATE and a GSettings condition - retarget it
tmp=$(mktemp)
cat > "$tmp" <<'EOF'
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
install_file "$tmp" /etc/xdg/autostart/onboard-autostart.desktop 644
rm -f "$tmp"

echo "=== 5. services + host resolution ==="
SUDO systemctl enable ssh >/dev/null 2>&1
# lightdm is a static unit in Ubuntu (pulled in via the display-manager
# alias), so `systemctl enable` on it only prints a warning - check the
# alias instead.
SUDO systemctl enable display-manager.service >/dev/null 2>&1 || true
grep -q 'mipad2' /etc/hosts || SUDO sh -c 'echo "127.0.1.1 mipad2" >> /etc/hosts'

echo "=== done - reboot to verify ==="
