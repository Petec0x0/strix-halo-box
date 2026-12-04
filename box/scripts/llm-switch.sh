#!/bin/bash
# Usage: llm-switch.sh qwen|inkling|video|deepseek|status
#   qwen     -> Qwen3.8-Flash-Next alone (~115 GB; stops Inkling and ComfyUI)
#   inkling  -> Inkling-2-Mini + ComfyUI (content pipeline: text + images, ~100 GB)
#   video    -> ComfyUI alone (LTX-2.3 BF16 video peaks at ~110 GB; stops the LLMs)
#   deepseek -> DeepSeek-V4.1-Flash Coder alone, experimental (all RAM + ~60 GB swap;
#               loads in ~3 min, much slower than Qwen -- see docs/box.md)
COMFY=http://127.0.0.1:8188
free_comfy() {   # make ComfyUI drop cached models, then wait until the RAM is really back
  systemctl --user is-active -q comfyui || return 0
  curl -s -m 10 -X POST $COMFY/free -H 'Content-Type: application/json' \
       -d '{"unload_models": true, "free_memory": true}' >/dev/null
  for i in $(seq 1 30); do
    [ "$(free -g | awk '/^Mem:/{print $7}')" -ge "$1" ] && return 0
    sleep 1
  done
  echo "warning: ComfyUI still holds memory after 30 s" >&2
}
disk_swap_gb() {  # swap that isn't zram (zram is compressed RAM, no real headroom)
  swapon --show=NAME,SIZE --bytes --noheadings | awk '$1 !~ /zram/ {s += $2} END {print int(s / 1e9)}'
}
case "$1" in
  qwen)    systemctl --user start gufo-qwen ;;
  inkling) free_comfy 60; systemctl --user start gufo-inkling comfyui ;;
  video)   systemctl --user stop gufo-inkling gufo-qwen llama-deepseek; systemctl --user start comfyui ;;
  deepseek)
    if [ ! -e ~/models/DeepSeek-V4.1-Flash-1017-Coder-GGUF/IQ2_XXS/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00006-of-00006.gguf ]; then
      echo "DeepSeek isn't downloaded (systemctl --user start ds41-download; see docs/box.md)" >&2; exit 1
    fi
    if [ "$(disk_swap_gb)" -lt 60 ]; then
      echo "DeepSeek needs ~60 GB of disk swap to load, and the box has $(disk_swap_gb) GB" >&2
      echo "(a reboot drops the swapfile). Add it with: sudo bash ~/strix-setup/add-swap.sh" >&2
      exit 1
    fi
    systemctl --user stop gufo-inkling gufo-qwen comfyui
    systemctl --user start llama-deepseek ;;
  status)  ;;
  *) echo "usage: $0 qwen|inkling|video|deepseek|status"; exit 1 ;;
esac
for s in gufo-qwen gufo-inkling comfyui llama-deepseek; do printf '%-14s %s\n' "$s" "$(systemctl --user is-active $s)"; done
