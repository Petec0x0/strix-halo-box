#!/bin/bash
# Root: adds an 80 GB swapfile, which DeepSeek (llm-switch.sh deepseek) needs to load.
#     sudo bash ~/strix-setup/add-swap.sh            # until the next reboot
#     sudo bash ~/strix-setup/add-swap.sh --persist  # also add it to /etc/fstab
# /home is btrfs: a swapfile there must be NOCOW (chattr +C) before any data is
# written, or swapon refuses it. fallocate/cp keep copy-on-write, so it's zero-filled
# with dd (~1 min). Priority -1 keeps it behind zram: it's only used when RAM runs out.
set -euo pipefail
F=/home/swapfile-ds41
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
if swapon --show=NAME --noheadings | grep -qx "$F"; then
  echo "$F is already active"
else
  if [ ! -f "$F" ] || ! lsattr "$F" | cut -d' ' -f1 | grep -q C; then
    rm -f "$F"
    truncate -s 0 "$F"
    chattr +C "$F"
    dd if=/dev/zero of="$F" bs=1M count=81920 status=progress
    chmod 600 "$F"
    mkswap "$F"
  fi
  swapon -p -1 "$F"
fi
if [ "${1:-}" = --persist ] && ! grep -q "^$F " /etc/fstab; then
  echo "$F none swap defaults,pri=-1 0 0" >> /etc/fstab
  echo "added to /etc/fstab"
fi
swapon --show
