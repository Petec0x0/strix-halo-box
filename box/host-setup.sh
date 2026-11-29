#!/usr/bin/env bash
# One-time host setup for a Strix Halo box (Ryzen AI Max+ 395, 128 GB) on
# Fedora, following kyuz0's strix-halo-toolboxes.com guide plus the fixes we
# needed on Fedora 45. Needs root:  sudo bash box/host-setup.sh
# Safe to re-run. Reboot afterwards for the kernel parameters to apply.
set -euo pipefail
ARGS="amd_iommu=off amdgpu.gttsize=126976 ttm.pages_limit=32505856"
STAMP=$(date +%Y%m%d-%H%M%S)
USER_NAME="${SUDO_USER:-$(logname)}"

echo "== 1/7 Kernel parameters (GPU may use ~124 GB of the 128 GB): $ARGS"
cp -a /etc/default/grub "/etc/default/grub.bak-$STAMP"
cp -a /etc/kernel/cmdline "/etc/kernel/cmdline.bak-$STAMP"
grubby --update-kernel=ALL --args="$ARGS"
# So future kernel updates keep the same parameters:
grep -q 'ttm.pages_limit' /etc/default/grub ||
  sed -i "s|^GRUB_CMDLINE_LINUX=\"\(.*\)\"|GRUB_CMDLINE_LINUX=\"\1 $ARGS\"|" /etc/default/grub
grep -q 'ttm.pages_limit' /etc/kernel/cmdline ||
  sed -i "1s|[[:space:]]*\$| $ARGS|" /etc/kernel/cmdline
grub2-mkconfig -o /boot/grub2/grub.cfg >/dev/null 2>&1

echo "== 2/7 tuned: accelerator-performance, also after reboots"
systemctl enable --now tuned
# Fedora's tuned-ppd (power-profiles daemon) resets tuned to "balanced" at
# every boot. Map its "performance" mode to accelerator-performance and make
# that its saved default -- the saved mode lives in /etc/tuned/ppd_base_profile.
if [ -f /etc/tuned/ppd.conf ]; then
  cp -a /etc/tuned/ppd.conf "/etc/tuned/ppd.conf.bak-$STAMP"
  sed -i 's/^default=.*/default=performance/; s/^performance=.*/performance=accelerator-performance/' /etc/tuned/ppd.conf
  echo performance > /etc/tuned/ppd_base_profile
  systemctl restart tuned-ppd || true
fi
tuned-adm profile accelerator-performance
tuned-adm active

echo "== 3/7 Never suspend (it's a server; the login screen would otherwise suspend it)"
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
sudo -u "$USER_NAME" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u "$USER_NAME")/bus" \
  gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type nothing 2>/dev/null || true

echo "== 4/7 Keep $USER_NAME's model servers running with nobody logged in"
loginctl enable-linger "$USER_NAME"

echo "== 5/7 Tools: podman, pipx, git, nvtop (GPU monitor), python3"
dnf install -y podman pipx git nvtop python3

echo "== 6/7 A working H.264 encoder for content-gen's videos"
# Fedora's ffmpeg-free has no libx264, and its OpenH264 is the noopenh264
# stub until Cisco's real library is swapped in (repo enabled by default).
dnf install -y ffmpeg-free
rpm -q noopenh264 >/dev/null 2>&1 && dnf swap -y noopenh264 openh264 || dnf install -y openh264

echo "== 7/7 Wi-Fi power saving off"
# On this box's MediaTek MT7925 (mt7925e), power saving dropped 40-50% of
# packets at full signal, which kept killing the clients' SSH tunnels.
# NetworkManager setting for future connections, iw for the current one.
mkdir -p /etc/NetworkManager/conf.d
printf '[connection]\nwifi.powersave = 2\n' > /etc/NetworkManager/conf.d/90-wifi-powersave-off.conf
for dev in $(iw dev 2>/dev/null | awk '/Interface/{print $2}'); do
  iw dev "$dev" set power_save off && echo "   $dev: $(iw dev "$dev" get power_save)"
done

echo
echo "Host settings applied. Reboot for the kernel parameters: sudo reboot"
