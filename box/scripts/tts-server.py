#!/usr/bin/env python3
"""Natural, expressive speech for content-gen: Qwen3-TTS 1.7B VoiceDesign on the GPU.

Runs inside the ComfyUI image (its ROCm PyTorch) with the venv ~/tts-env
(qwen-tts + transformers 4.57.3 on top of the image's packages). See tts.service.

POST /speak  JSON {"text": "...", "voice": "who is speaking: age, sex, accent, timbre",
                   "style": "how this line is said: emotion, pace, volume",
                   "language": "English", "seed": 7, "steady": false}
             -> audio/wav (24 kHz mono, 16-bit)
  steady=false: every line is designed from voice + style (acted, but the voice can
                drift a little between lines) -- for drama characters.
  steady=true:  the voice is designed once (voice + style, a fixed sample sentence) and
                every line is cloned from it with the Base model, so it sounds the same
                all video -- for narrators. Needs ~/tts-models/Qwen3-TTS-1.7B-Base.
GET  /health -> {"ok": true, "loaded": bool}

The model loads on the first request (~10 s) and is dropped again after
TTS_IDLE_UNLOAD seconds without work, so it holds no memory between jobs.
One request runs at a time; the GPU is the bottleneck anyway.
"""
import io
import json
import os
import re
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import numpy as np
import soundfile as sf
import torch

MODEL_DIR = os.path.expanduser(os.getenv("TTS_MODEL", "~/tts-models/Qwen3-TTS-1.7B-VoiceDesign"))
BASE_DIR = os.path.expanduser(os.getenv("TTS_BASE_MODEL", "~/tts-models/Qwen3-TTS-1.7B-Base"))
REF_TEXT = ("Hello, and welcome. Let me tell you something interesting today, step by step, "
            "so that it is easy to follow. Are you ready? Let's begin.")
PORT = int(os.getenv("TTS_PORT", "8189"))
IDLE_UNLOAD = int(os.getenv("TTS_IDLE_UNLOAD", "900"))
MAX_CHARS = 400  # longer text is split at sentence ends; quality drops on very long inputs

_model = None
_base = None
_prompts: dict = {}   # (voice, style, seed) -> voice clone prompt
_lock = threading.Lock()
_last_used = time.time()


def _load():
    global _model
    if _model is None:
        from qwen_tts import Qwen3TTSModel
        t = time.time()
        _model = Qwen3TTSModel.from_pretrained(
            MODEL_DIR, device_map="cuda:0", dtype=torch.bfloat16, attn_implementation="sdpa")
        print(f"loaded {MODEL_DIR} in {time.time() - t:.1f} s", flush=True)
    return _model


def _load_base():
    global _base
    if _base is None:
        from qwen_tts import Qwen3TTSModel
        t = time.time()
        _base = Qwen3TTSModel.from_pretrained(
            BASE_DIR, device_map="cuda:0", dtype=torch.bfloat16, attn_implementation="sdpa")
        print(f"loaded {BASE_DIR} in {time.time() - t:.1f} s", flush=True)
    return _base


def has_base() -> bool:
    return os.path.exists(os.path.join(BASE_DIR, ".done"))   # written once the download is verified


def _unload_when_idle():
    global _model, _base
    while True:
        time.sleep(30)
        with _lock:
            if (_model is not None or _base is not None) and time.time() - _last_used > IDLE_UNLOAD:
                _model = _base = None
                _prompts.clear()
                torch.cuda.empty_cache()
                print("idle: models unloaded", flush=True)


def _chunks(text: str) -> list[str]:
    sentences = re.split(r"(?<=[.!?])\s+", text.strip())
    out, cur = [], ""
    for s in sentences:
        if cur and len(cur) + 1 + len(s) > MAX_CHARS:
            out.append(cur)
            cur = s
        else:
            cur = f"{cur} {s}".strip()
    if cur:
        out.append(cur)
    return out or [text]


def instruct_for(voice: str, style: str) -> str:
    voice, style = voice.strip().rstrip("."), style.strip().rstrip(".")
    if voice and style:
        return f"{voice}. {style}."
    return (voice or style) + ("." if voice or style else "")


def _clone_prompt(voice: str, style: str, language: str, seed: int):
    key = (voice, style, language, seed)
    if key not in _prompts:
        torch.manual_seed(seed)
        wavs, sr = _load().generate_voice_design(text=REF_TEXT, language=language,
                                                 instruct=instruct_for(voice, style))
        _prompts[key] = _load_base().create_voice_clone_prompt(ref_audio=(wavs[0], sr), ref_text=REF_TEXT)
        print(f"designed a steady voice: {instruct_for(voice, style)[:70]!r}", flush=True)
    return _prompts[key]


def speak(text: str, voice: str, style: str, language: str, seed: int,
          steady: bool = False) -> tuple[np.ndarray, int]:
    global _last_used
    with _lock:
        steady = steady and has_base()
        parts, sr = [], 24000
        for i, chunk in enumerate(_chunks(text)):
            torch.manual_seed(seed + i)
            if steady:
                wavs, sr = _load_base().generate_voice_clone(
                    text=chunk, language=language, voice_clone_prompt=_clone_prompt(voice, style, language, seed))
            else:
                wavs, sr = _load().generate_voice_design(
                    text=chunk, language=language, instruct=instruct_for(voice, style))
            parts.append(np.asarray(wavs[0], dtype=np.float32))
            if i:  # a short breath between chunks
                parts.insert(-1, np.zeros(int(sr * 0.25), dtype=np.float32))
        _last_used = time.time()
    return np.concatenate(parts), sr


class Handler(BaseHTTPRequestHandler):
    def _send(self, code: int, body: bytes, ctype: str = "application/json"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self._send(200, json.dumps({"ok": True, "loaded": _model is not None,
                                        "steady": has_base()}).encode())
        else:
            self._send(404, b'{"error": "not found"}')

    def do_POST(self):
        if self.path != "/speak":
            return self._send(404, b'{"error": "not found"}')
        try:
            req = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
            text = str(req.get("text", "")).strip()
            if not text:
                return self._send(400, b'{"error": "text is empty"}')
            t = time.time()
            audio, sr = speak(text, str(req.get("voice", "")), str(req.get("style", "")),
                              str(req.get("language", "English")), int(req.get("seed", 0)),
                              bool(req.get("steady", False)))
            buf = io.BytesIO()
            sf.write(buf, audio, sr, format="WAV", subtype="PCM_16")
            took = time.time() - t
            print(f"{len(audio) / sr:5.1f} s of speech in {took:5.1f} s: {text[:60]!r}", flush=True)
            self._send(200, buf.getvalue(), "audio/wav")
        except Exception as exc:  # report, keep serving
            print(f"error: {exc!r}", flush=True)
            self._send(500, json.dumps({"error": str(exc)}).encode())

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    threading.Thread(target=_unload_when_idle, daemon=True).start()
    print(f"tts-server on 127.0.0.1:{PORT}, model {MODEL_DIR}", flush=True)
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
