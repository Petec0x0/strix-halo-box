#!/usr/bin/env bash
# Test download: ISTA-DASLab DeepSeek-V4.1-Flash-1017 GSQ-RCO "Coder" (IQ2_XXS backbone,
# 72.1 GB, half the experts pruned) + the shared Engram tables (110.6 GB), pinned
# revision, then SHA256-verified. Done marker: ~/strix-setup/ds41coder-download.done
#
# Plain HTTP with curl, resumable: this repo is stored in Hugging Face's xet format,
# and the hf CLI refuses large xet files without xet -- while xet itself wrote
# nothing on this connection (on the old hotspot and again on the MiFi). The
# resolve URL still serves the files over plain HTTP.
set -uo pipefail
REPO=ISTA-DASLab/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-GGUF
REV=54229d38d588a66d1c6cff08af7b281b9326c656
DIR=~/models/DeepSeek-V4.1-Flash-1017-Coder-GGUF
SUMS=~/strix-setup/ds41coder.sha256sum
log() { echo "[$(date '+%F %T')] $*"; }

get() {  # get <path in repo> <exact size in bytes>
  local path=$1 size=$2 out="$DIR/$1" url="https://huggingface.co/$REPO/resolve/$REV/$1"
  mkdir -p "$(dirname "$out")"
  if [ -f "$out" ] && [ "$(stat -c%s "$out")" -eq "$size" ]; then log "have $path"; return 0; fi
  log "downloading $path ($(( size / 1000000000 )) GB)"
  while :; do
    have=$(stat -c%s "$out.part" 2>/dev/null || echo 0)
    [ "$have" -ge "$size" ] && break
    code=$(curl -sSL --connect-timeout 30 --speed-limit 10000 --speed-time 120 \
           -C - -o "$out.part" -w "%{http_code}" "$url"); rc=$?
    case "$code" in
      401|403|404|410) log "PERMANENT ERROR: HTTP $code for $path"; exit 2 ;;
    esac
    [ $rc -eq 0 ] && continue
    log "interrupted at $(( $(stat -c%s "$out.part" 2>/dev/null || echo 0) / 1000000 )) MB (curl $rc, HTTP $code), resuming in 30 s"
    sleep 30
  done
  if [ "$(stat -c%s "$out.part")" -ne "$size" ]; then log "PERMANENT ERROR: $path is larger than expected"; exit 2; fi
  mv "$out.part" "$out"; log "finished $path"
}

log "1/4 llama.cpp containers (ROCm + Vulkan builds, for comparison)"
for img in docker.io/kyuz0/amd-strix-halo-toolboxes:rocm-10.0 docker.io/kyuz0/amd-strix-halo-toolboxes:vulkan-radv; do
  podman image exists "$img" || until podman pull -q "$img"; do log "pull of $img failed, retrying in 60 s"; sleep 60; done
done
log "2/4 backbone (72.1 GB), then 3/4 Engram lookup tables (110.6 GB)"
# smallest first: backbone shards, then the Engram file (order of the size column)
sort -n -k2 ~/strix-setup/ds41coder.files | while read -r sum size path; do get "$path" "$size" || exit $?; done || exit $?
# llama.cpp opens the Engram file as shard 6 of the backbone
ln -sf ../DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf \
  "$DIR/IQ2_XXS/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00006-of-00006.gguf"
log "4/4 verifying SHA256"
if (cd "$DIR" && sha256sum -c "$SUMS"); then
  touch ~/strix-setup/ds41coder-download.done; log "ALL DONE, all files verified"
else
  log "SHA256 check FAILED"; exit 1
fi
