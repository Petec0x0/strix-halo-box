#!/bin/bash
# Qwen-Image-Edit-2511 (Lightning 4-step merged, fp8, ComfyUI-ready, 20.4 GB) for
# same-face drama shots: each shot is drawn from the characters' reference portraits.
# Plain resumable curl + SHA-256 (hf/xet downloads stall on this network -- see docs/box.md).
# Run in the background:  nohup ~/strix-setup/download-edit.sh > ~/download-edit.log 2>&1 &
set -euo pipefail
NAME=qwen_image_edit_2511_fp8_e4m3fn_scaled_lightning_comfyui_4steps_v1.0.safetensors
SHA=16d03fd9bab36b0a588e77db23825629df62ab99fc3e62f3a36887b201dcc36f
URL=https://huggingface.co/lightx2v/Qwen-Image-Edit-2511-Lightning/resolve/main/$NAME
DEST=~/comfy-models/diffusion_models/$NAME
[ -f "$DEST.done" ] && { echo "already downloaded"; exit 0; }
until curl -L --fail -C - --retry 20 --retry-delay 15 --speed-limit 10000 --speed-time 120 -o "$DEST.part" "$URL"; do
  echo "$(date +%T) interrupted, resuming in 30 s"; sleep 30
done
echo "$(date +%T) checking SHA-256..."
echo "$SHA  $DEST.part" | sha256sum -c -
mv "$DEST.part" "$DEST" && touch "$DEST.done"
echo "$(date +%T) done: $DEST"
