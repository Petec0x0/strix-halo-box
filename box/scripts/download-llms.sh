#!/usr/bin/env bash
# Downloads the Cockpit-pinned Gufo bundles into ~/models (Cockpit's default
# layout) and checks every file against Cockpit's SHA256. Safe to re-run:
# finished files are skipped, partial ones resume.
set -uo pipefail
HF=~/.venvs/hf/bin/hf
M=~/models
# Plain sequential HTTP: writes as it goes and resumes cleanly on a slow/flaky hotspot.
export HF_HUB_DISABLE_XET=1

get() {  # repo revision local_dir file...
  local repo=$1 rev=$2 dir=$3; shift 3
  echo "[$(date +%T)] downloading $repo@${rev:0:7} -> $dir : $*"
  until $HF download "$repo" "$@" --revision "$rev" --local-dir "$dir"; do
    echo "[$(date +%T)] download failed, retrying in 30s"; sleep 30
  done
}
BAD=0
check() {  # file sha256
  if echo "$2  $1" | sha256sum -c --quiet - 2>/dev/null; then echo "OK   $1"; else echo "BAD  $1"; BAD=$((BAD+1)); fi
}

INK=unsloth/Inkling-2-Mini-GGUF; INK_REV=8078d149286eec7193795413b9e0643da6d11fa1
QW=unsloth/Qwen3.8-Flash-Next-GGUF; QW_REV=38bb39ee97821de2c9009abb7e93950eec396e66

# 1) Inkling 2 Mini Q4XL + DSpark (18.1 GB) - content pipeline model
get $INK $INK_REV $M/Inkling-2-Mini-GGUF Inkling-2-Mini-UD-Q4_K_XL.gguf dspark-Inkling-2-Mini-Q8_0.gguf
# 2) Qwen3.8 Flash Next UD-Q4_K_XL + shared-Q8 MTP (114 GB) - coding model
get $QW $QW_REV $M/Qwen3.8-Flash-Next-GGUF-Gufo MTP/mtp-Qwen3.8-Flash-Next-shared-Q8_0.gguf \
  UD-Q4_K_XL/Qwen3.8-Flash-Next-UD-Q4_K_XL-00001-of-00004.gguf \
  UD-Q4_K_XL/Qwen3.8-Flash-Next-UD-Q4_K_XL-00002-of-00004.gguf \
  UD-Q4_K_XL/Qwen3.8-Flash-Next-UD-Q4_K_XL-00003-of-00004.gguf \
  UD-Q4_K_XL/Qwen3.8-Flash-Next-UD-Q4_K_XL-00004-of-00004.gguf
# 3) Qwen3.8 vision projector (0.9 GB)
get $QW $QW_REV $M/Qwen3.8-Flash-Next-GGUF-Gufo/vision mmproj-BF16.gguf

echo "[$(date +%T)] verifying SHA256"
check $M/Inkling-2-Mini-GGUF/Inkling-2-Mini-UD-Q4_K_XL.gguf e64276656f072e9b2197a61723667cbdb71da66a716ffd966e572c21088f3cd3
check $M/Inkling-2-Mini-GGUF/dspark-Inkling-2-Mini-Q8_0.gguf 3da00cf7c31bbe5662b3c0d373ecf782d74d32ef43990acc158ce60c2add72e0
Q=$M/Qwen3.8-Flash-Next-GGUF-Gufo
check $Q/UD-Q4_K_XL/Qwen3.8-Flash-Next-UD-Q4_K_XL-00001-of-00004.gguf 4448186216b3af4cc558bbce2c3213f01608f8f8b2e5267a9767971dd3ec8082
check $Q/UD-Q4_K_XL/Qwen3.8-Flash-Next-UD-Q4_K_XL-00002-of-00004.gguf 3f342f1c1580473f1ee94ddd5b28206e8c07a70fa1a366f59d1d6c922919a6c9
check $Q/UD-Q4_K_XL/Qwen3.8-Flash-Next-UD-Q4_K_XL-00003-of-00004.gguf 56758f40269cad5cd9b0d3d6fbae0f40f6d5be6de49e4ab392dbe83157d9cbd3
check $Q/UD-Q4_K_XL/Qwen3.8-Flash-Next-UD-Q4_K_XL-00004-of-00004.gguf 753bda48b98ba4f1636134a90a967de1b2d3908a236c026e464777342e53510a
check $Q/MTP/mtp-Qwen3.8-Flash-Next-shared-Q8_0.gguf 5ff54097406a905cf3a724c709124ceb0e3e10235ee862298969e91c96fa96e6
check $Q/vision/mmproj-BF16.gguf 2e788f8c511d8093c7b43cb87b2fd7e14228340318057f8fb20c86df2efe2355
if [ "$BAD" -eq 0 ]; then touch ~/strix-setup/llm-download.done; echo "[$(date +%T)] ALL DONE, all files verified"; else echo "[$(date +%T)] $BAD file(s) failed SHA256"; exit 1; fi
