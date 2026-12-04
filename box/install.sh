#!/usr/bin/env bash
# Installs the box's model services for the current user (no root needed).
# Run on the box from a checkout of this repo, after host-setup.sh + reboot:
#     bash box/install.sh
# Safe to re-run: it updates the scripts/units, never deletes models, and the
# download services skip themselves once their *.done marker exists.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETUP=~/strix-setup
UNITS=~/.config/systemd/user
GUFO_IMG=docker.io/kyuz0/amd-strix-halo-toolboxes:rocm-10.0-gufo
COMFY_IMG=docker.io/kyuz0/amd-strix-halo-comfyui:latest

mkdir -p "$SETUP" "$UNITS" ~/models ~/comfy-models ~/comfy-outputs ~/.cache/gufo-qwen
install -m 755 "$HERE"/scripts/*.sh "$SETUP"/
install -m 644 "$HERE"/scripts/*.py "$HERE"/scripts/ds41coder.* "$SETUP"/
install -m 644 "$HERE"/systemd/*.service "$HERE"/systemd/*.timer "$UNITS"/
echo "scripts -> $SETUP, units -> $UNITS"

if [ ! -x ~/.venvs/hf/bin/hf ]; then
  echo "creating ~/.venvs/hf (Hugging Face CLI for the model downloads)"
  python3 -m venv ~/.venvs/hf
  ~/.venvs/hf/bin/pip install -q "huggingface_hub[cli]"
fi

for img in "$GUFO_IMG" "$COMFY_IMG"; do
  podman image exists "$img" || { echo "pulling $img"; podman pull "$img"; }
done

systemctl --user daemon-reload
# Downloads (skip once done), the content pipeline (Inkling + ComfyUI) at boot,
# and the daily output cleanup. gufo-qwen is started on demand by llm-switch.sh.
# DeepSeek is optional: its download (ds41-download, 183 GB) and service
# (llama-deepseek) are installed but only run when started by hand.
systemctl --user enable llm-download.service comfy-download.service \
  gufo-inkling.service comfyui.service comfy-cleanup.timer
systemctl --user start --no-block llm-download.service comfy-download.service
systemctl --user start comfy-cleanup.timer
echo
echo "Installed. Model downloads run in the background:"
echo "  tail -f $SETUP/download-llms.log $SETUP/download-comfy.log"
echo "When they finish:  $SETUP/llm-switch.sh inkling   (then: status | qwen | video)"
