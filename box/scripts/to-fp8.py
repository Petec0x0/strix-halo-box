# Qwen-Image bf16 -> fp8_e4m3fn: the big 2-D weight matrices of the transformer blocks become
# fp8 (ComfyUI upcasts them per layer while it runs), norms/biases/embeddings stay bf16.
import sys, torch
from safetensors import safe_open
from safetensors.torch import save_file
src, dst = sys.argv[1], sys.argv[2]
out, n8 = {}, 0
with safe_open(src, "pt") as f:
    meta = f.metadata()
    for k in f.keys():
        t = f.get_tensor(k)
        if t.ndim == 2 and "transformer_blocks." in k and k.endswith(".weight"):
            t = t.to(torch.float8_e4m3fn); n8 += 1
        out[k] = t
print(f"{len(out)} tensors, {n8} to fp8", flush=True)
save_file(out, dst, metadata=meta)
