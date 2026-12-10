#!/bin/bash
# Usage: llm-switch.sh qwen|re|content|video|status   (inkling = old name for content; dual-re = alias for re)
#   qwen    -> Qwen3.8-Flash-Next alone (~115 GB; stops content/re and ComfyUI)
#   re      -> Qwen4-35B-A3B Q8_0 (:18080, 262K) + Qwen3.8-27B Q8_0 (:18081, 131K) (~88 GB combined)
#   content -> Qwen4-35B-A3B Q4_K_M + ComfyUI + natural speech (tts: loads on use, ~8 GB)
#   video   -> ComfyUI alone (LTX-2.3 BF16 video peaks at ~110 GB; stops the LLMs and tts)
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
case "$1" in
  qwen)            systemctl --user start gufo-qwen ;;
  re|dual-re)      systemctl --user stop gufo-qwen llama-qwen4 comfyui tts; systemctl --user start llama-qwen4-q8 llama-qwen38-27b ;;
  content|inkling) free_comfy 60; systemctl --user start llama-qwen4 comfyui tts ;;
  video)           systemctl --user stop llama-qwen4 gufo-qwen llama-qwen4-q8 llama-qwen38-27b tts; systemctl --user start comfyui ;;
  status)          ;;
  *) echo "usage: $0 qwen|re|content|video|status"; exit 1 ;;
esac
for s in gufo-qwen llama-qwen4 llama-qwen4-q8 llama-qwen38-27b comfyui tts; do printf '%-16s %s\n' "$s" "$(systemctl --user is-active $s)"; done
