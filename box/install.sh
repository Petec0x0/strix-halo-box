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
install -m 644 "$HERE"/scripts/*.py "$HERE"/scripts/*.files "$SETUP"/
install -m 644 "$HERE"/systemd/*.service "$HERE"/systemd/*.timer "$UNITS"/
# ComfyUI fixes loaded as a custom node (comfyui.service bind-mounts this folder)
mkdir -p "$SETUP"/comfy-nodes/strix_fixes
install -m 644 "$HERE"/comfy-nodes/strix_fixes/*.py "$SETUP"/comfy-nodes/strix_fixes/
echo "scripts -> $SETUP, units -> $UNITS"

if [ ! -x ~/.venvs/hf/bin/hf ]; then
  echo "creating ~/.venvs/hf (Hugging Face CLI for the model downloads)"
  python3 -m venv ~/.venvs/hf
  ~/.venvs/hf/bin/pip install -q "huggingface_hub[cli]"
fi

for img in "$GUFO_IMG" "$COMFY_IMG"; do
  podman image exists "$img" || { echo "pulling $img"; podman pull "$img"; }
done

if [ ! -f ~/tts-env/lib/python3.13/site-packages/zz_opt_venv.pth ]; then
  # Natural speech (tts.service): qwen-tts on top of the ComfyUI image's ROCm PyTorch.
  # qwen-tts pins transformers 4.57.3; the image has 5.x, so the venv shadows it.
  echo "creating ~/tts-env (Qwen3-TTS)"
  podman run --rm --security-opt label=disable -e HOME=$HOME -v $HOME:$HOME "$COMFY_IMG" bash -c '
    cd $HOME && /opt/venv/bin/python -m venv tts-env &&
    echo /opt/venv/lib/python3.13/site-packages > tts-env/lib/python3.13/site-packages/zz_opt_venv.pth &&
    tts-env/bin/pip install -q --no-deps qwen-tts &&
    tts-env/bin/pip install -q transformers==4.57.3 accelerate==1.12.0 librosa soundfile onnxruntime sox'
fi
[ -f ~/tts-models/Qwen3-TTS-1.7B-VoiceDesign/model.safetensors ] ||
  { mkdir -p ~/tts-models; nohup bash "$SETUP"/download-tts.sh > ~/tts-models/get.log 2>&1 & }

systemctl --user daemon-reload
# Downloads (skip once done), the content pipeline (Qwen4 + ComfyUI + tts) at boot,
# and the daily output cleanup. gufo-qwen is started on demand by llm-switch.sh.
systemctl --user enable llm-download.service comfy-download.service re-download.service \
  llama-qwen4.service comfyui.service tts.service comfy-cleanup.timer
systemctl --user start --no-block llm-download.service comfy-download.service re-download.service
systemctl --user start comfy-cleanup.timer
echo
echo "Installed. Model downloads run in the background:"
echo "  tail -f $SETUP/download-llms.log $SETUP/download-qwen4.log $SETUP/download-re.log $SETUP/download-comfy.log ~/tts-models/get.log"
echo "When they finish:  $SETUP/llm-switch.sh content   (then: status | qwen | re | video)"
