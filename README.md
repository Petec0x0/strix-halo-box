# strix-halo-box

Everything for using a **Strix Halo** box (Ryzen AI Max+ 395, 128 GB unified
memory) as a private local-AI server, from any PC on the same network:

- **box/**: rebuilds the box. Host setup, systemd services for the model
  servers (Gufo LLMs, ComfyUI), pinned model downloads, the mode switcher.
- **client/**: the `strix` command for **Windows** (`strix.ps1`) and
  **Linux/macOS** (`strix`). It manages the SSH tunnel, switches what the box
  has loaded, and opens opencode on the coding model.
- **docs/box.md**: how the box is set up, measured performance, lessons learned,
  and troubleshooting.

Nothing is exposed to the network: the servers listen only on the box's own
`127.0.0.1`, and clients reach them through an SSH tunnel (key auth). On every
client the same two ports appear:

| Local port | What |
|---|---|
| `http://127.0.0.1:18080/v1` | Primary loaded LLM (OpenAI-compatible: chat completions, tool calls, vision on Qwen) |
| `http://127.0.0.1:18081/v1` | Secondary deep-reasoning LLM in `re` mode (`Qwen3.8-27B-Q8_0`) |
| `http://127.0.0.1:8188` | ComfyUI (Qwen-Image 2512, LTX-2.3 image→video) |
| `http://127.0.0.1:8189` | Natural speech for content-gen (Qwen3-TTS VoiceDesign: `POST /speak`) |

## What the box can run

Only 128 GB is available, so the box runs one **mode** at a time:

| Mode | Loaded | Use it for |
|---|---|---|
| `content` *(boot default)* | Qwen4-35B-A3B + ComfyUI | Writing, summarising, JSON, reading photos, plus image/video generation (e.g. content-gen). `inkling` still works as its old name |
| `qwen` | Qwen3.8-Flash-Next (262K context) | Coding agents: ~77 tok/s writing code, 1,660 tok/s reading prompts, working tool calls |
| `re` *(alias: `dual-re`)* | Qwen4-35B-A3B Q8_0 (:18080, 262K) + Qwen3.8-27B Q8_0 (:18081, 131K) | Dual-model reverse engineering & security research: fast MoE agent + dense 27B deep reasoner loaded side-by-side (~88 GB) |
| `video` | ComfyUI alone | LTX-2.3 video clips, which need ~110 GB |

## Add this PC (Windows or Linux/macOS)

You need `git`, `ssh`, and on Linux/macOS also `curl` and `python3`. For
coding, also install [opencode](https://opencode.ai). Then:

**1. Clone and install** (the box's IP and user go into
`~/.config/strix/config`, and are only needed the first time):

```bash
# Linux / macOS
git clone <this repo> ~/strix-halo-box && cd ~/strix-halo-box
client/install.sh --host 192.168.100.143 --user cutebird0x0
```
```powershell
# Windows (PowerShell)
git clone <this repo> $HOME\strix-halo-box; cd $HOME\strix-halo-box
.\client\install.ps1 -BoxHost 192.168.100.143 -User cutebird0x0
```

**2. Give this PC an SSH key for the box.** The installer checks for one and
prints these commands if it's missing. You type the box user's password once:

```bash
# Linux / macOS
ssh-keygen -t ed25519 -f ~/.ssh/strixhalo_pc -C "strix-$(hostname)"
ssh-copy-id -i ~/.ssh/strixhalo_pc.pub cutebird0x0@192.168.100.143
```
```powershell
# Windows
ssh-keygen -t ed25519 -f $HOME\.ssh\strixhalo_pc
type $HOME\.ssh\strixhalo_pc.pub | ssh cutebird0x0@192.168.100.143 "mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
```

**3. Check it:** `strix status`. On the first connection, `strix` records
the box's SSH host key (`accept-new`: it accepts a new host, but refuses if a
known host's key ever changes).

## Using it

```text
strix status              tunnel, mode, memory, what's answering
strix qwen                switch to Qwen for coding; waits until it answers (~90 s)
strix re                  switch to dual-RE mode: Qwen4 Q8_0 (:18080) + Qwen3.8-27B Q8_0 (:18081)
strix code                ...then open opencode on Qwen in the current folder
strix re-code             ensure dual-RE mode, then open opencode on Qwen4 Q8_0 (with 27B via /models)
strix code run "…"        one-shot opencode prompt on Qwen
strix content             back to the default mode (Qwen4 + ComfyUI; old name: inkling)
strix video               ComfyUI alone
strix tunnel [start|stop] the background tunnel (any command starts it)
strix opencode-config     the provider block, to use the box's models in any opencode session
strix delete-files <sha256>…  delete the box's copies of these files (content-gen's Delete button)
```

- **The tunnel runs in the background** and reconnects after sleep, Wi-Fi
  drops or a box reboot. Its log is in `%LOCALAPPDATA%\strix\tunnel.log`
  (Windows) or `~/.local/state/strix/tunnel.log` (Linux/macOS).
- **Switches won't kill a render.** `strix` refuses while ComfyUI is busy (for
  example a content-gen video) unless you add `--force` / `-Force`.
- **Shared box:** a mode change affects every PC using the box. Check
  `strix status` before switching if someone else might be using it.
- **`strix code` needs no opencode setup.** It starts a private opencode
  server with its own config (the box's provider, with Qwen as the default)
  merged over yours, and your own default model is left alone. The first
  run on a new PC also installs opencode's OpenAI-compatible adapter, so it
  takes longer once.
- **To use the box's models in normal opencode sessions too,** paste the
  output of `strix opencode-config` into `~/.config/opencode/opencode.json(c)`,
  then pick `strix/Qwen3.8-Flash-Next-UD-Q4_K_XL` with `/models`.
- **If the box's IP changes,** re-run the installer with the new host, then
  `strix tunnel stop` (a running tunnel keeps trying the old address; the
  next command starts a new one). For one shell only, set `STRIX_HOST`. It's
  best to reserve the box's address in your router (see
  [docs/box.md](docs/box.md)).
- **Other tools** (Cursor, Continue, aider, plain scripts) can use the box the
  same way: point them at `http://127.0.0.1:18080/v1` with any API key, using
  the model id `strix status` shows.

## Projects using the box

- **content-gen**: `LLM_PROVIDER=local`, `IMAGE_PROVIDER=comfyui`, and
  `ANIMATE_BEFORE_CMD=strix video` / `ANIMATE_AFTER_CMD=strix content`
  around its video clips. See that repo's `.env.example`.

## The box itself

How it's set up, the measured numbers, how to rebuild it from scratch
(`sudo bash box/host-setup.sh`, then `bash box/install.sh`), and what went
wrong along the way: **[docs/box.md](docs/box.md)**.
