# Streams chat completions from a local OpenAI-compatible server and measures
# prefill (prompt tokens / time-to-first-token) and decode (tokens/s).
import json, sys, time, urllib.request
URL = sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:18080/v1/chat/completions"
MODEL = sys.argv[2] if len(sys.argv) > 2 else "Inkling-2-Mini"
filler = " ".join(f"Item {i}: the quick brown fox jumps over the lazy dog near river {i % 17}." for i in range(600))
CASES = [
    ("short prompt, 512 tokens out", "Write a detailed 400-word story about a lighthouse keeper.", 512),
    ("long prompt (~10K), 256 out", filler + "\n\nSummarize the pattern in the list above in 150 words.", 256),
]
for name, prompt, n in CASES:
    body = json.dumps({"model": MODEL, "messages": [{"role": "user", "content": prompt}],
                       "max_tokens": n, "stream": True, "stream_options": {"include_usage": True},
                       "reasoning_effort": "none", "think": False, "temperature": 0.7}).encode()
    req = urllib.request.Request(URL, body, {"Content-Type": "application/json"})
    t0 = time.time(); first = None; pieces = 0; usage = None
    with urllib.request.urlopen(req, timeout=600) as r:
        for line in r:
            line = line.decode().strip()
            if not line.startswith("data:") or line.endswith("[DONE]"): continue
            ev = json.loads(line[5:])
            if ev.get("usage"): usage = ev["usage"]
            for ch in ev.get("choices", []):
                d = ch.get("delta", {})
                if d.get("content") or d.get("reasoning_content") or d.get("reasoning"):
                    if first is None: first = time.time()
                    pieces += 1
    t1 = time.time()
    pt = usage.get("prompt_tokens") if usage else None
    ct = usage.get("completion_tokens") if usage else pieces
    print(f"{name}: prompt={pt} tok, ttft={first-t0:.2f}s, prefill={pt/(first-t0):.0f} tok/s | "
          f"out={ct} tok in {t1-first:.2f}s = {ct/(t1-first):.1f} tok/s")
