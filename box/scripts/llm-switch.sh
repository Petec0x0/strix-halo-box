#!/bin/bash
# Usage: llm-switch.sh qwen|inkling|video|status
#   qwen    -> Qwen3.8-Flash-Next alone (~115 GB; stops Inkling and ComfyUI)
#   inkling -> Inkling-2-Mini + ComfyUI (content pipeline: text + images, ~100 GB)
#   video   -> ComfyUI alone (LTX-2.3 BF16 video peaks at ~110 GB; stops the LLMs)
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
  qwen)    systemctl --user start gufo-qwen ;;
  inkling) free_comfy 60; systemctl --user start gufo-inkling comfyui ;;
  video)   systemctl --user stop gufo-inkling gufo-qwen; systemctl --user start comfyui ;;
  status)  ;;
  *) echo "usage: $0 qwen|inkling|video|status"; exit 1 ;;
esac
for s in gufo-qwen gufo-inkling comfyui; do printf '%-14s %s\n' "$s" "$(systemctl --user is-active $s)"; done
