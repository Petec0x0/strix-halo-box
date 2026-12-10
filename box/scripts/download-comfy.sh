#!/bin/bash
# Downloads the ComfyUI image + video models into ~/comfy-models with kyuz0's own scripts
# (same as Cockpit's model manager), xet disabled for the hotspot.
set -uo pipefail
IMG=docker.io/kyuz0/amd-strix-halo-comfyui:latest
LOG=~/strix-setup/download-comfy.log
log(){ echo "[$(date +%T)] $*" | tee -a "$LOG"; }
podman image exists $IMG || podman pull $IMG >>"$LOG" 2>&1 || { log "pull failed"; exit 1; }
run(){ log "running $*"
  podman run --rm --userns=keep-id --security-opt label=disable \
    -e HOME=$HOME -e HF_HUB_DISABLE_XET=1 -e HF_XET_HIGH_PERFORMANCE=0 -e HF_HUB_DISABLE_PROGRESS_BARS=1 \
    -v $HOME:$HOME -w $HOME $IMG bash -c "$*" >>"$LOG" 2>&1 || { log "FAILED: $*"; exit 1; }; }
# 1) Image: Qwen-Image 2512 BF16 + Lightning 4-step LoRA  (~51 GB), then an fp8 copy of it
run /opt/get_qwen_image.sh 1 bf16
run /opt/get_qwen_image.sh 3
# fp8 copy (20 GB): content-gen loads it as fp8, so images fit next to the LLM in content
# mode (the bf16 file needs ~40 GB, about twice that while loading, and ran out of memory).
D=~/comfy-models/diffusion_models
[ -f $D/qwen_image_2512_fp8_e4m3fn.safetensors ] ||
  run "/opt/venv/bin/python ~/strix-setup/to-fp8.py $D/qwen_image_2512_bf16.safetensors $D/qwen_image_2512_fp8_e4m3fn.safetensors"
touch ~/strix-setup/comfy-image.done; log "IMAGE MODELS DONE"
# 2) Video: LTX-2.3 22B distilled BF16, no LoRA  (~57 GB)
run /opt/get_ltx2.sh bf16-common
run /opt/get_ltx2.sh bf16-distilled
touch ~/strix-setup/comfy-download.done; log "ALL COMFY MODELS DONE"
