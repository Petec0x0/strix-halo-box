# The Strix Halo box

A GMKtec EVO-X3: Ryzen AI Max+ 395 ("Strix Halo", Radeon 8060S iGPU,
gfx1151), 128 GB of unified LPDDR5X memory, 2 TB SSD, Fedora 45. Everything
runs in kyuz0's Strix Halo containers
([strix-halo-toolboxes.com](https://strix-halo-toolboxes.com/)) as **user**
systemd services. Every server listens only on the box's own `127.0.0.1`,
and clients reach them through an SSH tunnel, so nothing is exposed to the
network. To use the box from a PC, see the [README](../README.md) (the
`strix` command).

**Network:** the box is on an always-on MiFi router at `192.168.100.143`
(Wi-Fi interface `wlp99s0`), so it keeps serving while you're away. Before
30 Nov 2026 it was on a phone hotspot at `172.20.10.13`, which is the
setup some numbers below were measured on. The address comes from the
router's DHCP. Reserve it in the router's settings, using the box's Wi-Fi
MAC address (`ip link show wlp99s0`), so it never changes. If it does
change, re-run the client installer on each PC with the new address
(`client/install.sh --host <ip>` or `.\client\install.ps1 -BoxHost <ip>`),
then `strix tunnel stop` so the tunnel reconnects to it. The first
connection to a new address records the same host key under it.

The repo's `box/` folder has everything needed to rebuild it:

| Path | What it is |
|---|---|
| `box/host-setup.sh` | One-time root setup: kernel memory parameters, performance profile, no-suspend, H.264 encoder |
| `box/install.sh` | Installs the services and scripts below for your user, pulls the containers, and starts the model downloads |
| `box/systemd/` | The user services (installed to `~/.config/systemd/user/`) |
| `box/scripts/llm-switch.sh` | Switches what's loaded: `inkling` / `qwen` / `video` / `deepseek` / `status` (installed to `~/strix-setup/`) |
| `box/scripts/download-*.sh` | Pinned, SHA256-checked model downloads that can be resumed |
| `box/scripts/add-swap.sh` | Root: the 80 GB swapfile the `deepseek` mode needs (`--persist` also adds it to `/etc/fstab`) |
| `box/scripts/bench-llm.py` | Prefill / generation speed benchmark for the LLM server |

## What runs, and what fits

Only 128 GB is available (about 124 GB usable by the GPU), so the box runs
one **mode** at a time. Clients switch with `strix MODE`; on the box itself,
use `~/strix-setup/llm-switch.sh MODE` (run `status` to see which mode is
active):

| Mode | Loaded | Memory | Used for |
|---|---|---|---|
| `inkling` *(boot default)* | Inkling-2-Mini (Gufo, :18080) + ComfyUI (:8188) with Qwen-Image | ~100 GB at peak | Text + JSON + images, e.g. content-gen |
| `qwen` | Qwen3.8-Flash-Next (Gufo, :18080) only | ~115 GB | Coding agents (`strix code`, opencode model `strix/Qwen3.8-Flash-Next-UD-Q4_K_XL`) |
| `video` | ComfyUI only, running LTX-2.3 | peaks ~110 GB | Video clips (content-gen `--animate` switches to it and back by itself) |
| `deepseek` *(experimental)* | DeepSeek V4.1 Flash Coder (llama.cpp, :18080) only | all 124 GB + ~60 GB swap | Trying a bigger model on hard problems (`strix code --deepseek`). Slow, see [below](#deepseek-v41-flash-coder-experimental) |

All the LLMs serve on the same port, so tunnels and client configs never change.
A request for a model that isn't loaded gets HTTP 404 `model_not_found`.

| Service | Model / image | Notes |
|---|---|---|
| `gufo-inkling` | Inkling-2-Mini UD-Q4_K_XL + DSpark, 131K context | Enabled at boot. Loads in ~5 s |
| `gufo-qwen` | Qwen3.8-Flash-Next UD-Q4_K_XL + MTP + vision, 262K context | Not enabled at boot. Loads in ~68 s |
| `llama-deepseek` | DeepSeek-V4.1-Flash-1017 GSQ-RCO-Coder IQ2_XXS + Engram tables, 64K context | Not enabled at boot, never restarts by itself. Loads in 1.5–2.5 min. Plain llama.cpp (`rocm-10.0` toolbox), not Gufo |
| `comfyui` | `amd-strix-halo-comfyui:latest`; models in `~/comfy-models` | Enabled at boot. Outputs go to `~/comfy-outputs` |
| `comfy-cleanup.timer` | — | Deletes ComfyUI outputs older than 14 days (clients download their own copies) |
| `llm-download`, `comfy-download` | — | One-off downloads. They skip themselves once `~/strix-setup/*.done` exists |
| `ds41-download` | — | Optional DeepSeek download (183 GB), only when started by hand: `systemctl --user enable --now ds41-download` |

## Measured on this box (Nov 2026)

| What | Result |
|---|---|
| Inkling-2-Mini: prefill @12K tokens / generation | 2,111 tok/s / 79–88 tok/s (≈58 for creative writing) |
| Qwen3.8-Flash-Next: prefill @12K / code generation | 1,661 tok/s / ~77 tok/s (43–51 for prose; published: 1,739 / 59) |
| Qwen-Image 2512 + 4-step Lightning LoRA, 768×1344 | 12–13 s per image warm; 46 s for the first one after a restart |
| LTX-2.3 22B distilled, image→video with sound, 768×1344 | 4 s clip in 288 s; 8 s clip (longest narration) in 1,372 s — time grows faster than length; peak ~109–110 GB either way |
| content-gen `story`, 7 scenes, all local | ~3.5 min; ~8 min with `--animate 1` (a 4 s opening scene) |

### Qwen3.8-Flash-Next at deep context (5 Dec 2026)

As the `gufo-qwen` service runs it: Gufo 0.37.0, `rocm-10.0-gufo` image,
UD-Q4_K_XL + MTP + mmproj, `--context 262144 --think on --reasoning-effort high`.
Each prompt was real Python stdlib source with six planted notes at 3/25/30/50/75/97 %
depth, one of them a distractor. The questions needed three notes combined
(base port × staging multiplier + cluster offset), one exact 12-character hex
value, and one name. A unique first line meant no prompt-cache reuse. The
script ran on the box itself, with memory sampled every 0.5 s.

| Prompt | Wait for first token | Reading | Writing | Peak memory (GPU / whole box) | Answers |
|---|---|---|---|---|---|
| 7,920 tok | 4.8 s | 1,650 tok/s | 59.1 tok/s | 111.4 / 119.1 GB | 3/3 correct |
| 31,734 tok | 19.7 s | 1,607 tok/s | 59.5 tok/s | 111.4 / 119.1 GB | 3/3 correct |
| 64,349 tok | 40.6 s | 1,585 tok/s | 60.4 tok/s | 111.4 / 119.1 GB | 3/3 correct |
| 128,286 tok | 83.2 s | 1,541 tok/s | 60.0 tok/s | 111.3 / 118.9 GB | 3/3 correct |
| 199,557 tok | 132.8 s | 1,503 tok/s | 55.7 tok/s | 111.4 / 119.1 GB | 3/3 correct |

"Writing" includes the thinking (1.2–3K tokens per answer). Every answer
showed the right calculation and never used the distractor port. Memory doesn't
grow with depth: Gufo reserves the full 262K context when it loads (GPU
memory is 111.4 GB idle too). Nothing crashed, and the journal and kernel log
were clean.

**Real use agrees.** The journal held 2,307 real requests (opencode, 29 Nov–5 Dec),
up to 238K tokens:

| Prompt depth | Requests | Median writing speed (10th percentile) | Reading speed, uncached prompts ≥ 8K |
|---|---|---|---|
| < 16K | 69 | 61 (44) tok/s | 1,613 tok/s |
| 32–64K | 259 | 58 (49) tok/s | 1,529 tok/s |
| 96–128K | 434 | 59 (49) tok/s | 1,466 tok/s |
| 160–200K | 477 | 56 (48) tok/s | 1,462 tok/s |
| 200–238K | 262 | 54 (47) tok/s | 1,449 tok/s |

**An opencode agent session to 170K tokens** (opencode 2.1.2, as `strix code run` runs it):
it read 12 stdlib modules (434 KB) page by page and found a planted marker line. It
then wrote a report of line, def and class counts, checked it with a Python one-liner,
and fixed it. That was 21 tool calls (16 read, glob, write, edit, 2 shell) and
19 requests from 752 to 169,850 tokens, in 252 s. Every tool call was well
formed and completed. There were no empty replies, retries or loops. The
marker and all 12 rows of counts were correct. Writing ran at 59–90 tok/s,
because MTP drafts code well.

**What this means for the warnings in a third-party report** (written for
stock llama.cpp builds): none of them shows up on this setup.

- *"UD-Q4_K_XL crashes at 32K"*: no. It ran to 200K in the test and to 238K in real use.
- *"Fast tokens, but noise past 1–32K"*: no. 15/15 answers were correct from 8K to 200K,
  and the agent session was correct at 170K.
- *"Decode falls off a cliff past ~1K without hipCUB"*: no. Writing goes from 59–60 tok/s
  to 56 at 200K (real use: 61 down to 54).
- *Chat template and tool calls*: Gufo's built-in template gave 21/21 well-formed
  calls. Of 2,307 real requests, 2,303 ended normally. The 4 that hit the length
  limit were benchmark prompts with a small `max_tokens`.

## Running a client on the box itself

Projects can also run directly on the box (content-gen was tested on Fedora
45): `http://127.0.0.1:18080/v1` and `:8188` are already local there, so no
tunnel or `strix` client is needed. Switch modes with
`~/strix-setup/llm-switch.sh MODE`. For example, content-gen's `.env` on the
box would use `ANIMATE_BEFORE_CMD=~/strix-setup/llm-switch.sh video` and
`ANIMATE_AFTER_CMD=~/strix-setup/llm-switch.sh inkling`.

## Rebuilding from scratch

1. Install Fedora (45 tested), create your user, and enable SSH key login.
2. `sudo bash box/host-setup.sh`, then `sudo reboot`. Check it with
   `cat /proc/cmdline` (look for `ttm.pages_limit`) and `tuned-adm active`
   (should say `accelerator-performance`).
3. `bash box/install.sh`. Downloads total ~265 GB: LLMs 133 GB, image model
   51 GB, video model 57 GB, containers 23 GB. On the original phone hotspot
   (~3–4 MB/s) that takes about a day; the downloads resume after drops and
   reboots. Follow progress with `tail -f ~/strix-setup/download-*.log`.
4. When `~/strix-setup/llm-download.done` and `comfy-download.done` both
   exist, run `~/strix-setup/llm-switch.sh inkling`.
5. Optional, for the `deepseek` mode: `systemctl --user enable --now ds41-download`
   (183 GB, ~47 h on the MiFi; done when `~/strix-setup/ds41coder-download.done`
   exists), then `sudo bash ~/strix-setup/add-swap.sh --persist`.

## Things we learned the hard way

- **`--disable-mmap` (kyuz0's ComfyUI default) runs out of memory next to an LLM.**
  ComfyUI copied each model into ~49 GB of RAM before the GPU copy, and the
  kernel killed it while it loaded Qwen-Image beside Inkling. Without the
  flag, ComfyUI's own memory is 2.3 GB and the first image loads in 46 s
  instead of 86 s. We saw none of the ">64 GB mmap is slow" problem with
  these models.
- **`--cache-none --disable-smart-memory` (also kyuz0 defaults) reload ~48 GB for every image**:
  81 s per image instead of 13 s. We removed both.
- **kyuz0's Qwen-Image 4-step workflow loads the *Edit* model's Lightning LoRA.**
  content-gen builds its own graph that uses
  `Qwen-Image-2512-Lightning-4steps-V1.0-bf16`.
- **Qwen-Image paints any text it's given.** "Name: personality" text in prompts
  came out as garbled captions, so content-gen's scene prompts carry only
  visual appearance.
- **Wi-Fi power saving dropped half the packets.** On the box's MediaTek
  MT7925 (`mt7925e`), with power saving on (NetworkManager's default), the box
  lost 40–51% of packets even at full signal (-47 dBm), while the laptop on
  the same hotspot lost none. Tunnels died every ~2 minutes and mode switches
  took 105 s instead of ~7. With power saving off (step 7 of `host-setup.sh`),
  loss is 0% and latency dropped from 73 ms to 7 ms. If tunnels keep dropping,
  check this first: `iw dev wlp99s0 get power_save`.
- **ComfyUI ignored SIGTERM.** Python ran as the container's first process, so
  each stop waited 15 s for a SIGKILL that systemd logged as a failure. Fixed
  with podman's `--init` (now 0.2 s).
- **Hugging Face xet downloads stall on a hotspot** (124 connections, nothing
  written to disk). All download scripts set `HF_HUB_DISABLE_XET=1` and
  download with plain sequential HTTP instead.
- **Newer Hugging Face repos are xet-only, and xet writes nothing on the MiFi
  either.** For those, `hf download` with xet disabled refuses big files ("too
  large to be downloaded using the regular download method") and kept retrying
  forever without writing a byte. `download-ds41coder.sh` skips the `hf` CLI
  and uses resumable `curl` on `https://huggingface.co/<repo>/resolve/<commit>/<file>`,
  which still serves plain HTTP (~1.3 MB/s on the MiFi), then checks SHA256.
  It exits with code 2 on a permanent error (404, no access) so systemd stops
  retrying it.
- **Fedora's tuned-ppd resets the performance profile at every boot.** The real
  setting is `/etc/tuned/ppd_base_profile`; `host-setup.sh` sets it.
- **Fedora's ffmpeg can't encode H.264 out of the box**: there's no libx264, and
  `noopenh264` is a stub. `host-setup.sh` swaps in Cisco's `openh264`.
  content-gen test-encodes one frame to pick an encoder, and stops with this
  hint if none works.
- **LTX-2.3's workflows are published only in ComfyUI's editor format.** The API
  version in content-gen's `pipeline/workflows/` was exported with ComfyUI's
  own frontend (`app.graphToPrompt()`).
- **Gufo refuses requests over 8 MiB** (`--max-request-bytes`, default 8388608) with
  HTTP 413 `payload_too_large`, before it reads them. Opencode sessions with
  screenshots reach that long before the context fills. The last accepted
  requests before each refusal were 6.5–8.0 MB but only ~106–145K tokens. The
  journal shows 8 refusals (30 Nov–3 Dec), and each one ended that turn. Since
  5 Dec, `gufo-qwen` passes `--max-request-bytes 67108864` (64 MiB). It's a
  server option, so it goes before `llm`. A 16 MB request with an image now gets
  an answer in 7 s. `gufo-inkling` still has the 8 MiB default. Find refusals with
  `journalctl --user -u gufo-qwen | grep payload_too_large`.
- **Parallel agents at deep context take turns on one session** (`--sessions 1`). On
  30 Nov, three ~135–220K conversations shared only a 14K prefix. Each
  turn re-read ~190K tokens (~130 s) and waited another 150–500 s in the queue.
  At that depth, run one agent at a time.
- **`--draft-tokens` is ignored by Gufo 0.37** (each model sets its own draft
  length), so the services don't pass it.

## DeepSeek V4.1 Flash Coder (experimental)

[ISTA-DASLab's GSQ-RCO-Coder](https://huggingface.co/ISTA-DASLab/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-GGUF)
build of DeepSeek-V4.1-Flash-1017: half of the 384 routed experts pruned for
coding, the rest at IQ2_XXS (2 bits), 477B parameters. It's in two parts in
`~/models/DeepSeek-V4.1-Flash-1017-Coder-GGUF`:

- the 72 GB model itself (`IQ2_XXS/`, five shards), and
- DeepSeek's 110 GB "Engram" tables (`DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf`).
  These are lookup tables read one row per token, meant to stay on the SSD.
  llama.cpp opens them as the model's sixth shard, through a symlink in `IQ2_XXS/`.

It's here for trying a much bigger model on hard problems, where waiting is
fine. Through `strix code --deepseek` it reads files and calls tools normally: asked to identify two hash functions in a small C file, it named both correctly (FNV-1a, Java's String.hashCode) in 65 s, counting opencode's startup. For everyday coding, Qwen is much faster:

| Measured 4 Dec 2026 (`bench-llm.py`) | Qwen3.8-Flash-Next | DeepSeek V4.1 Coder |
|---|---|---|
| Writing, short prompt | 40 tok/s | 19 tok/s |
| Writing after a ~10K-token prompt | 52 tok/s | 18 tok/s |
| Reading a ~10K-token prompt | 1,611 tok/s | 131 tok/s |
| Wait before the first word of a ~10K-token answer | 7.6 s | 83 s |
| Load time | ~70–100 s | 95 s–2.5 min |

How it was made to fit, and what to watch:

- **It needs llama.cpp b11870 or newer.** Gufo has no bundle for it, so
  `llama-deepseek` runs kyuz0's plain `rocm-10.0` toolbox.
- **`-ot per_layer_token_embd.weight=CPU` is required.** That tensor is the
  Engram table. Without it, `-ngl 99` copies all 110 GB into GPU memory and the
  kernel kills llama-server within a minute (`journalctl -k | grep "Killed process"`).
- **Even then, loading needs ~60 GB of disk swap.** RAM use climbs to the full
  124 GB, and in our test 63 GB went to swap and stayed there while it
  answered. That's probably why reading prompts is so slow. The box's 8 GB of
  zram is compressed RAM, which doesn't help, so `add-swap.sh` adds an 80 GB
  swapfile, and `llm-switch.sh deepseek` refuses to start without at least
  60 GB of disk swap. Without `--persist`, a reboot removes it. Each load
  writes tens of GB of swap to the SSD.
- **A swapfile on btrfs (`/home`) has to be made NOCOW.** `fallocate` + `mkswap`
  gave a file that `swapon` wouldn't use. It has to be `chattr +C` while
  still empty, then zero-filled with `dd`, which is what `add-swap.sh` does.
- **Context is 64K** (`-c 65536`) so opencode's ~10K-token instructions fit,
  with room for code. The model supports 1M, but memory is the limit here.
- Its model card's `--reasoning-effort 50` isn't accepted by this llama.cpp,
  which takes `minimal`/`low`/`medium`/`high`/`xhigh`/`max`. The service uses `medium`.

To remove it: `strix qwen`, then on the box
`rm -r ~/models/DeepSeek-V4.1-Flash-1017-Coder-GGUF ~/strix-setup/ds41coder-download.done`,
and `sudo swapoff /home/swapfile-ds41 && sudo rm /home/swapfile-ds41`
(and remove its line from `/etc/fstab` if it was added with `--persist`).

## Troubleshooting

From a client PC, `strix status` covers most of this, and the tunnel log
(`%LOCALAPPDATA%\strix\tunnel.log` or `~/.local/state/strix/tunnel.log`)
shows connection drops. On the box:

```bash
~/strix-setup/llm-switch.sh status                  # what's running
iw dev wlp99s0 get power_save                       # must say "off" (see above)
ping -c 40 -i 0.25 $(ip route | awk '/default/{print $3; exit}')   # packet loss to the router
journalctl --user -u comfyui -n 50                  # ComfyUI log (same for gufo-inkling / gufo-qwen / llama-deepseek)
swapon --show                                       # disk swap (the deepseek mode needs ~60 GB)
journalctl -k | grep -i "killed process"            # did something run out of memory?
free -g                                             # memory in use
curl -s 127.0.0.1:18080/v1/models                   # which LLM is loaded
nvtop                                               # live GPU use
```

If content-gen says the LLM is unreachable right after an `--animate` run
that failed, the restore step may not have run. Run `strix inkling`, or on
the box `~/strix-setup/llm-switch.sh inkling`.
