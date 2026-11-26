#!/bin/sh
# Mi Pad 2 (latte) RT5659 codec bring-up for Xubuntu 24.04 / kernel 6.8.0-149.
#
# Order matters here:
#   1. GPIO 593 (DSDT RTK3 GpioIo 0x51) powers the RT5659 on I2C 0x1b.
#   2. The codec driver must be bound before the machine driver builds its DAI
#      links, otherwise the codec component never becomes part of the card.
#   3. snd-intel-sst-acpi probes its ACPI device (808622A8:00) at module load
#      time.  udev auto-loads it early, long before our machine driver has
#      registered, so the probe fails with "No matching machine driver found"
#      and the module stays bound to a device it already gave up on.  Force a
#      re-probe after the machine driver is in place.
set -eu

GPIO=593

if [ ! -e /sys/class/gpio/gpio${GPIO} ]; then
  printf '%s\n' "$GPIO" > /sys/class/gpio/export || true
fi
printf out > /sys/class/gpio/gpio${GPIO}/direction 2>/dev/null || true
printf 1 > /sys/class/gpio/gpio${GPIO}/value 2>/dev/null || true

modprobe snd-soc-rt5659 || true
if [ -e /sys/bus/i2c/drivers/rt5659/bind ]; then
  printf '10EC5659:01\n' > /sys/bus/i2c/drivers/rt5659/bind 2>/dev/null || true
fi

modprobe snd-soc-sst-cht-bsw-rt5659

# Re-probe the SST ACPI device now that the machine driver is registered.
if lsmod | grep -q '^snd_intel_sst_acpi'; then
  rmmod snd_intel_sst_acpi 2>/dev/null || true
fi
modprobe snd-intel-sst-acpi

# Wait for the card to appear before touching the mixer.
i=0
while [ "$i" -lt 30 ]; do
  if [ -e /proc/asound/cards ] && grep -q chtrt5659 /proc/asound/cards 2>/dev/null; then
    break
  fi
  sleep 1
  i=$((i + 1))
done

# RT5659 defaults leave the DAC-to-speaker mixer path muted.
# Enable the complete AIF1 -> DAC1 -> DAC2 -> Class-D path.
for control in \
  "Stereo DAC MIXL DAC L1" \
  "Stereo DAC MIXR DAC R1" \
  "Stereo DAC MIXL DAC L2" \
  "Stereo DAC MIXR DAC R2" \
  "SPO L MIX DAC L2" \
  "SPO R MIX DAC R2" \
  "SPKVOL L" \
  "SPKVOL R"; do
  amixer -c 0 sset "$control" on >/dev/null 2>&1 || true
done
# The Class-D speaker path uses DAC L2/R2, which must be fed from IF1
# (TDM slots 2/3); the reset default (IF2 DAC) has no data on this board.
amixer -c 0 sset "DAC L2 Mux" "IF1 DAC2" >/dev/null 2>&1 || true
amixer -c 0 sset "DAC R2 Mux" "IF1 DAC2" >/dev/null 2>&1 || true
amixer -c 0 sset "Speaker" 39 >/dev/null 2>&1 || true
amixer -c 0 sset "Ext Spk" on >/dev/null 2>&1 || true
amixer -c 0 sset "SPO" on >/dev/null 2>&1 || true
exit 0
