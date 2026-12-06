#!/usr/bin/env bash
# Qwen4-35B-A3B at a pinned revision, SHA256-verified, plus llama.cpp/Gufo containers
# new enough for Qwen4 (llama.cpp PR #33626, merged 2026-12-03; Gufo 0.40). Pulled
# under their dated tags, so the images the running services use are not replaced.
#   download-qwen4.sh ggml   ggml-org Q4_K_M + MTP + Q8_0 vision (35.5 GB): what
#                            llama-qwen4.service (content mode) runs
#   download-qwen4.sh gufo   the bundle Gufo 0.40 pins: Unsloth UD-Q4_K_XL + MTP +
#                            BF16 vision (39.1 GB); Gufo refuses the Q8_0 vision file
# Done marker: ~/strix-setup/qwen4-<bundle>-download.done
#
# Plain HTTP with curl, resumable: newer Hugging Face repos are xet-only, and
# neither xet nor `hf download` works on this connection.
set -uo pipefail
BUNDLE=${1:-ggml}
case "$BUNDLE" in
  gufo) REPO=unsloth/Qwen4-35B-A3B-GGUF; REV=85a51187d937d87d799be9a10fa30732ee31432c
        DIR=~/models/Qwen4-35B-A3B-GGUF-Gufo; FILES=~/strix-setup/qwen4-gufo.files ;;
  ggml) REPO=ggml-org/Qwen4-35B-A3B-GGUF; REV=d41263c4956a3c8eaec6b6f3b7139b0f82fb7f2e
        DIR=~/models/Qwen4-35B-A3B-GGUF; FILES=~/strix-setup/qwen4.files ;;
  *) echo "usage: $0 gufo|ggml" >&2; exit 2 ;;
esac
IMAGES="docker.io/kyuz0/amd-strix-halo-toolboxes:rocm-10.0_20261205T070025
docker.io/kyuz0/amd-strix-halo-toolboxes:rocm-10.0-gufo_20261205T173053"
log() { echo "[$(date '+%F %T')] $*"; }

get() {  # get <path in repo> <exact size in bytes>
  local path=$1 size=$2 out="$DIR/$1" url="https://huggingface.co/$REPO/resolve/$REV/$1"
  mkdir -p "$(dirname "$out")"
  if [ -f "$out" ] && [ "$(stat -c%s "$out")" -eq "$size" ]; then log "have $path"; return 0; fi
  log "downloading $path ($(( size / 1000000 )) MB)"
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

log "1/3 $BUNDLE model files, smallest first"
sort -n -k2 "$FILES" | while read -r sum size path; do get "$path" "$size" || exit $?; done || exit $?
log "2/3 verifying SHA256"
(cd "$DIR" && awk '{print $1 "  " $3}' "$FILES" | sha256sum -c -) || { log "SHA256 check FAILED"; exit 1; }
log "3/3 containers"
for img in $IMAGES; do
  podman image exists "$img" || until podman pull -q "$img"; do log "pull of $img failed, retrying in 60 s"; sleep 60; done
done
touch ~/strix-setup/qwen4-$BUNDLE-download.done; log "ALL DONE, all files verified"
