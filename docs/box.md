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
| `box/scripts/llm-switch.sh` | Switches what's loaded: `content` / `qwen` / `video` / `status` (installed to `~/strix-setup/`) |
| `box/scripts/download-*.sh` | Pinned, SHA256-checked model downloads that can be resumed |
| `box/scripts/tts-server.py` | The speech server behind `tts.service` (voice described in words, emotion per line) |
| `box/scripts/bench-llm.py` | Prefill / generation speed benchmark for the LLM server |

## What runs, and what fits

Only 128 GB is available (about 124 GB usable by the GPU), so the box runs
one of three **modes**. Clients switch with `strix MODE`; on the box itself,
use `~/strix-setup/llm-switch.sh MODE` (run `status` to see which mode is
active):

| Mode | Loaded | Memory | Used for |
|---|---|---|---|
| `content` *(boot default; old name `inkling`)* | Qwen4-35B-A3B (llama.cpp, :18080) + ComfyUI (:8188) with Qwen-Image (fp8) + natural speech (tts, :8189) | ~79 GB at peak, + ~8 GB while speaking | Text + JSON + reading photos + making images, e.g. content-gen (opencode model `strix/Qwen4-35B-A3B`) |
| `qwen` | Qwen3.8-Flash-Next (Gufo, :18080) only | ~115 GB | Coding agents (`strix code`, opencode model `strix/Qwen3.8-Flash-Next-UD-Q4_K_XL`) |
| `video` | ComfyUI only, running LTX-2.3 (tts stopped too) | peaks ~110 GB | Video clips (content-gen `--animate` switches to it and back by itself) |

Both LLMs serve on the same port, so tunnels and client configs never change.
A request for a model that isn't loaded gets HTTP 404 `model_not_found`.

| Service | Model / image | Notes |
|---|---|---|
| `llama-qwen4` | Qwen4-35B-A3B Q4_K_M (ggml-org) + MTP + vision, 131K context; kyuz0 `rocm-10.0` llama.cpp image pinned to build 13004 | Enabled at boot. Loads in ~10 s |
| `gufo-qwen` | Qwen3.8-Flash-Next UD-Q4_K_XL + MTP + vision, 262K context | Not enabled at boot. Loads in ~68 s |
| `comfyui` | `amd-strix-halo-comfyui:latest`; models in `~/comfy-models` | Enabled at boot. Outputs go to `~/comfy-outputs` |
| `tts` | Qwen3-TTS 12Hz 1.7B VoiceDesign (`~/tts-models`, `box/scripts/download-tts.sh`) in the ComfyUI image with the `~/tts-env` venv (qwen-tts, transformers 4.57.3) | Enabled at boot; stopped in qwen and video mode. `POST /speak {text, voice, style, seed}` → WAV. Loads the model on first use, drops it after 15 min idle |
| `comfy-cleanup.timer` | — | Deletes ComfyUI outputs older than 14 days (clients download their own copies) |
| `llm-download`, `qwen4-download`, `comfy-download` | — | One-off downloads. They skip themselves once `~/strix-setup/*.done` exists |

## Measured on this box (Nov 2026)

| What | Result |
|---|---|
| Inkling-2-Mini (content mode until 6 Dec): prefill @12K tokens / generation | 2,111 tok/s / 79–88 tok/s (≈58 for creative writing) |
| Qwen4-35B-A3B on llama.cpp (content mode since 6 Dec): prefill @12K / generation | 1,143 tok/s (10.7 s to first token) / ~51 tok/s |
| Qwen3.8-Flash-Next: prefill @12K / code generation | 1,661 tok/s / ~77 tok/s (43–51 for prose; published: 1,739 / 59) |
| Qwen-Image 2512 + 4-step Lightning LoRA, 768×1344 | fp8 (what content-gen uses since 7 Dec): ~15 s per image warm, ~33 s for the first; bf16: 12–13 s / 46–56 s |
| LTX-2.3 22B distilled, image→video with sound, 768×1344 | 4 s clip in 288 s; 8 s clip (longest narration) in 1,372 s — time grows faster than length; peak ~109–110 GB either way |
| content-gen `video`, all local | 60 s drama ~9 min, 30 s story ~3 min (Qwen4); ~8 min more with `--animate 1` (a 4 s opening scene) |

### Qwen4-35B-A3B as the content model (6 Dec 2026)

Qwen4-35B-A3B (Apache-2.0, released 4 Dec) replaced Inkling-2-Mini in content
mode because it writes better scripts faster and can **see images**, so
content-gen's photo tools no longer send pictures to Gemini.

- **Build:** ggml-org's Q4_K_M (32.9 GB) + MTP draft + Q8_0 vision projector,
  on llama.cpp build 13004 (Qwen4 support landed in PR #33626, 3 Dec; the
  box's previous build 12912 couldn't load it). Q8_0 (49 GB) would not leave
  room for ComfyUI.
- **Its ~20B-parameter n-gram table** (`per_layer_token_embd`) stays on the SSD:
  `-lm mmap -lzm on -ot per_layer_token_embd=CPU`. Loaded, the server uses
  ~30 GB, and content mode peaked at **113 GB of GPU memory** while ComfyUI drew
  pictures (Inkling's mode: ~100 GB), with no swapping and no OOM kills.
- **Speed (`bench-llm.py`):** 51.5 tok/s writing a short answer; a ~12K-token
  prompt read at 1,143 tok/s (10.7 s to first token), then 51 tok/s. Slower per
  token than Inkling on Gufo (79–88 / 2,111), but it thinks far less: content-gen's
  scripts took 28–46 s instead of ~130 s.
- **Quality:** on the same three Create Video requests it got the lesson's
  math right (8-bit −5 = 1111 1011, checked backwards), wrote a drama with a
  real compromise, and gave the kids' story a clearer plot than Inkling.
  Reading a frame: an accurate description in 19 s; the Outfit Reader end to
  end in 10 s.
- **Reasoning levels are `low` / `high` / `xhigh`** (no `medium`: the server
  answers HTTP 400). content-gen falls back to the nearest level.
- **Gufo 0.40 has a Qwen4 loader** but only takes the bundle it pins (Unsloth
  UD-Q4_K_XL + a BF16 vision file, 39 GB): it refuses ggml-org's Q8_0 vision
  file. `download-qwen4.sh gufo` fetches that bundle.
- **Gufo vs llama.cpp (6 Dec), same prompts, same box:** Gufo writes at 82–97 tok/s
  (llama.cpp 54–60), reads a 16K-token prompt in 5.4 s (15.0 s), describes a
  picture in 2.5 s (4.3 s); all answers correct on both. But it holds **41 GB**
  (llama.cpp 29 GB), and with ComfyUI beside it a 60 s drama got down to 4.4 GB
  of free memory. **Content mode stays on llama.cpp:** in content-gen the writer
  is a small share of the time (pictures and voices are most of it), and the
  memory is what ComfyUI needs.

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
`ANIMATE_AFTER_CMD=~/strix-setup/llm-switch.sh content`.

## Rebuilding from scratch

1. Install Fedora (45 tested), create your user, and enable SSH key login.
2. `sudo bash box/host-setup.sh`, then `sudo reboot`. Check it with
   `cat /proc/cmdline` (look for `ttm.pages_limit`) and `tuned-adm active`
   (should say `accelerator-performance`).
3. `bash box/install.sh`. Downloads total ~280 GB: LLMs 150 GB, image model
   51 GB, video model 57 GB, containers 23 GB. On the original phone hotspot
   (~3–4 MB/s) that takes about a day; the downloads resume after drops and
   reboots. Follow progress with `tail -f ~/strix-setup/download-*.log`.
4. When `~/strix-setup/llm-download.done`, `qwen4-ggml-download.done` and
   `comfy-download.done` all exist, run `~/strix-setup/llm-switch.sh content`.
5. Optional, for dramas whose characters keep the same face in every shot:
   `setsid nohup bash ~/strix-setup/download-edit.sh > ~/download-edit.log 2>&1 < /dev/null &`
   (Qwen-Image-Edit 2511 with the 4-step Lightning speed-up merged in, fp8, 20.4 GB,
   SHA-256 checked; ~3.5 h on the MiFi). content-gen uses it as soon as ComfyUI lists it.

## Things we learned the hard way

- **`--disable-mmap` (kyuz0's ComfyUI default) runs out of memory next to an LLM.**
  ComfyUI copied each model into ~49 GB of RAM before the GPU copy, and the
  kernel killed it while it loaded Qwen-Image beside the content LLM (Inkling then). Without the
  flag, ComfyUI's own memory is 2.3 GB and the first image loads in 46 s
  instead of 86 s. We saw none of the ">64 GB mmap is slow" problem with
  these models.
- **Qwen-Image in bf16 ran out of memory next to Qwen4 (7 Dec).** Loading the
  39 GB file, ComfyUI held ~42 GB of RAM *and* the GPU copy, with Qwen4's 29 GB
  beside it: the kernel killed ComfyUI on the first picture of a story. content-gen
  now uses an fp8 copy (`to-fp8.py`: the transformer blocks' weight matrices to
  fp8, the rest bf16; 20 GB, made from the bf16 file in 20 s) and asks ComfyUI to
  keep it in fp8 (`weight_dtype: fp8_e4m3fn` -- with "default" ComfyUI quietly
  expands fp8 back to bf16 because the GPU has no fp8 maths). Content mode then
  peaks at 79 GB with 40 GB free (bf16: 113 GB, 4–12 GB free), at ~15 s per
  picture instead of ~13.5 s, with no visible loss.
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
- **Fedora's tuned-ppd resets the performance profile at every boot.** The real
  setting is `/etc/tuned/ppd_base_profile`; `host-setup.sh` sets it.
- **Fedora's ffmpeg can't encode H.264 out of the box**: there's no libx264, and
  `noopenh264` is a stub. `host-setup.sh` swaps in Cisco's `openh264`.
  content-gen test-encodes one frame to pick an encoder, and stops with this
  hint if none works.
- **LTX-2.3's workflows are published only in ComfyUI's editor format.** The API
  version in content-gen's `pipeline/workflows/` was exported with ComfyUI's
  own frontend (`app.graphToPrompt()`).
- **LTX-2.3 burned garbled fake subtitles into talking shots.** The distilled graph
  samples at cfg 1, where ComfyUI never runs the negative prompt, so "subtitles,
  text" there did nothing. Worse, the positive prompt's "No text, subtitles or
  captions on screen." and "lips moving clearly with the words" *caused* it.
  Measured with the same shot and seed: with that wording, text appeared in 2 of 2
  runs. Without it, 0 of 4 runs had text, with or without NAG. content-gen now keeps
  every mention of text out of the prompt. As a second guard it routes the
  negative prompt through the **Strix LTX NAG** node (Normalized Attention
  Guidance) in `box/comfy-nodes/strix_fixes`. Within the single cfg-1 pass, that
  node steers the video's text cross-attention away from the negative prompt, at
  about the same speed. ComfyUI's built-in `NAGuidance` patches a self-attention
  hook LTX never calls. KJNodes' `LTX2_NAG` skips LTX-2.3's adaLN modulation of
  the prompt. Strix LTX NAG follows the model's own path for both prompts.
  After editing `strix_fixes`, copy it to `~/strix-setup/comfy-nodes/strix_fixes/`
  and run `systemctl --user restart comfyui`.
- **Gufo refuses requests over 8 MiB** (`--max-request-bytes`, default 8388608) with
  HTTP 413 `payload_too_large`, before it reads them. Opencode sessions with
  screenshots reach that long before the context fills. The last accepted
  requests before each refusal were 6.5–8.0 MB but only ~106–145K tokens. The
  journal shows 8 refusals (30 Nov–3 Dec), and each one ended that turn. Since
  5 Dec, `gufo-qwen` passes `--max-request-bytes 67108864` (64 MiB). It's a
  server option, so it goes before `llm`. A 16 MB request with an image now gets
  an answer in 7 s. Find refusals with
  `journalctl --user -u gufo-qwen | grep payload_too_large`.
- **Parallel agents at deep context take turns on one session** (`--sessions 1`). On
  30 Nov, three ~135–220K conversations shared only a 14K prefix. Each
  turn re-read ~190K tokens (~130 s) and waited another 150–500 s in the queue.
  At that depth, run one agent at a time.
- **`--draft-tokens` is ignored by Gufo 0.37** (each model sets its own draft
  length), so the services don't pass it.

## Troubleshooting

From a client PC, `strix status` covers most of this, and the tunnel log
(`%LOCALAPPDATA%\strix\tunnel.log` or `~/.local/state/strix/tunnel.log`)
shows connection drops. On the box:

```bash
~/strix-setup/llm-switch.sh status                  # what's running
iw dev wlp99s0 get power_save                       # must say "off" (see above)
ping -c 40 -i 0.25 $(ip route | awk '/default/{print $3; exit}')   # packet loss to the router
journalctl --user -u comfyui -n 50                  # ComfyUI log (same for llama-qwen4 / gufo-qwen)
journalctl -k | grep -i "killed process"            # did something run out of memory?
free -g                                             # memory in use
curl -s 127.0.0.1:18080/v1/models                   # which LLM is loaded
nvtop                                               # live GPU use
```

If content-gen says the LLM is unreachable right after an `--animate` run
that failed, the restore step may not have run. Run `strix content`, or on
the box `~/strix-setup/llm-switch.sh content`.
