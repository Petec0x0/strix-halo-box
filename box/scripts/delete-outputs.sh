#!/bin/bash
# Delete the box's copies of files a client has deleted: ComfyUI outputs (pictures,
# video clips) and images uploaded to ComfyUI for animation.
#   delete-outputs.sh <sha256> [<sha256> ...]
# Files are matched by content (sha256), so the client needs no record of their
# names on the box: content-gen hashes a job's files before deleting the job folder.
# Prints "deleted N file(s)".
set -euo pipefail

declare -A want=()
for h in "$@"; do
    [[ "$h" =~ ^[0-9a-f]{64}$ ]] || { echo "not a sha256: $h" >&2; exit 2; }
    want[$h]=1
done
[ ${#want[@]} -gt 0 ] || { echo "deleted 0 file(s)"; exit 0; }

n=0
OUT="$HOME/comfy-outputs"
if [ -d "$OUT" ]; then
    while IFS= read -r line; do
        h=${line%% *}; f=${line#*  }
        if [ -n "${want[$h]:-}" ]; then rm -f -- "$f" && n=$((n + 1)); fi
    done < <(find "$OUT" -type f \( -name '*.png' -o -name '*.jpg' -o -name '*.webp' -o -name '*.mp4' -o -name '*.webm' \) -print0 \
             | xargs -0 -r sha256sum)
    find "$OUT" -mindepth 1 -type d -empty -delete 2>/dev/null || true
fi

# Uploads (animation input images) live inside the running ComfyUI container.
if podman container exists comfyui 2>/dev/null; then
    while IFS= read -r line; do
        h=${line%% *}; f=${line#*  }
        if [ -n "${want[$h]:-}" ]; then podman exec comfyui rm -f -- "$f" && n=$((n + 1)); fi
    done < <(podman exec comfyui sh -c 'find /opt/ComfyUI/input -type f -print0 | xargs -0 -r sha256sum' 2>/dev/null || true)
fi
echo "deleted $n file(s)"
