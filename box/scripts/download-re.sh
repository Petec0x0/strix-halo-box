#!/usr/bin/env bash
# Downloads the dual-model RE stack (`re` mode) at pinned revisions, SHA256-verified:
#   1) Qwen4-35B-A3B Q8_0 (ggml-org) + MTP + Q8_0 vision (~49 GB new; reuses mmproj/mtp
#      already in ~/models/Qwen4-35B-A3B-GGUF from content mode)
#   2) Qwen3.8-27B Q8_0 (unsloth) + BF16 vision + Q4_0 MTP (~31.3 GB)
# Done marker: ~/strix-setup/re-download.done
#
# Plain HTTP with curl, resumable (same pattern as download-qwen4.sh: avoids HF xet stalls).
set -uo pipefail

IMG="docker.io/kyuz0/amd-strix-halo-toolboxes:rocm-10.0_20261205T070025"
log() { echo "[$(date '+%F %T')] $*"; }

fetch_bundle() { # fetch_bundle <label> <repo> <rev> <dir> <files_list>
  local label=$1 repo=$2 rev=$3 dir=$4 files=$5
  log "=== $label ($repo@${rev:0:7}) ==="
  sort -n -k2 "$files" | while read -r sum size path; do
    [ -z "$path" ] && continue
    local out="$dir/$path"
    local url="https://huggingface.co/$repo/resolve/$rev/$path"
    mkdir -p "$(dirname "$out")"
    if [ -f "$out" ] && [ "$(stat -c%s "$out")" -eq "$size" ]; then
      log "have $path"
      continue
    fi
    log "downloading $path ($(( size / 1000000 )) MB)"
    while :; do
      local have code rc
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
    if [ "$(stat -c%s "$out.part")" -ne "$size" ]; then
      log "PERMANENT ERROR: $path size mismatch ($(stat -c%s "$out.part") != $size)"
      exit 2
    fi
    mv "$out.part" "$out"
    log "finished $path"
  done || return $?

  log "verifying SHA256 for $label"
  (cd "$dir" && awk '{print $1 "  " $3}' "$files" | sha256sum -c -) || {
    log "SHA256 check FAILED for $label"
    return 1
  }
}

fetch_bundle "Qwen4-35B-A3B Q8_0" \
  "ggml-org/Qwen4-35B-A3B-GGUF" \
  "d41263c4956a3c8eaec6b6f3b7139b0f82fb7f2e" \
  "$HOME/models/Qwen4-35B-A3B-GGUF" \
  "$HOME/strix-setup/qwen4-q8.files" || exit $?

fetch_bundle "Qwen3.8-27B Q8_0" \
  "unsloth/Qwen3.8-27B-GGUF" \
  "4af51b3542f775b0a8e4b310bfb3f17e01c306c9" \
  "$HOME/models/Qwen3.8-27B-GGUF" \
  "$HOME/strix-setup/qwen38-27b-q8.files" || exit $?

log "checking llama.cpp container $IMG"
podman image exists "$IMG" || until podman pull -q "$IMG"; do
  log "pull of $IMG failed, retrying in 60 s"
  sleep 60
done

touch "$HOME/strix-setup/re-download.done"
log "ALL DONE, dual-RE models verified"
