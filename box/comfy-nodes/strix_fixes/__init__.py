"""Small fixes for the kyuz0 ComfyUI image on this box, loaded as a custom node.

The unit bind-mounts this folder to /opt/ComfyUI/custom_nodes/strix_fixes.

1. LTX-2.3 audio encoding (lip-sync: "LTXV Audio VAE Encode") crashes with --bf16-vae:
   the mel spectrogram is float32 but the encoder weights are bfloat16 ("Input type
   (float) and bias type (c10::BFloat16) should be the same"). Cast the input to the
   weights' dtype. Decoding (the normal path) already works and is untouched.

2. "Strix LTX NAG": a negative prompt that works on the distilled LTX-2.3 model.
   The distilled graph samples at cfg 1, where ComfyUI never runs the negative prompt --
   so "subtitles, text" in it did nothing, and talking shots came out with garbled fake
   subtitles burned in. Normalized Attention Guidance (github.com/ChenDarYen/
   Normalized-Attention-Guidance) instead steers each video cross-attention away from the
   negative text, inside the single cfg-1 pass. ComfyUI's own NAGuidance node hooks a
   self-attention patch LTX never calls, and KJNodes' LTX2_NAG skips LTX-2.3's adaLN
   modulation of the prompt, so this follows the model's own code path
   (BasicAVTransformerBlock._apply_text_cross_attention) for both prompts.
"""
import torch

import comfy.ldm.common_dit
import comfy.ldm.modules.attention as _attention
from comfy.ldm.lightricks import av_model as _av
from comfy.ldm.lightricks import model as _ltx
from comfy.ldm.lightricks.vae import causal_audio_autoencoder as _cae

_original_encode = _cae.CausalAudioAutoencoder.encode


def _encode(self, x):
    weight = next(self.parameters(), None)
    if weight is not None and x.dtype != weight.dtype:
        x = x.to(weight.dtype)
    return _original_encode(self, x)


_cae.CausalAudioAutoencoder.encode = _encode


# ---------------------------------------------------------------- 2. LTX NAG
_NAG_KEY = "strix_nag"
_GuideMask = getattr(_ltx, "GuideAttentionMask", None)
_guide_attention = getattr(_ltx, "_attention_with_guide_mask", None)


def _attend(attn, q, context, mask, transformer_options):
    """CrossAttention.forward up to (not including) gating and to_out, for a given query."""
    k = attn.k_norm(attn.to_k(context)).to(q.dtype)
    v = attn.to_v(context).to(q.dtype)
    if mask is None:
        return _attention.optimized_attention(q, k, v, attn.heads, attn_precision=attn.attn_precision,
                                              transformer_options=transformer_options)
    if _GuideMask is not None and isinstance(mask, _GuideMask):
        return _guide_attention(q, k, v, attn.heads, mask, attn_precision=attn.attn_precision,
                                transformer_options=transformer_options)
    return _attention.optimized_attention(q, k, v, attn.heads, mask=mask, attn_precision=attn.attn_precision,
                                          transformer_options=transformer_options)


def _rms_adaln(x, scale, shift):
    try:   # what apply_cross_attention_adaln uses at inference
        import comfy.quant_ops
        return comfy.quant_ops.ck.rms_adaln(x, scale, shift)
    except (ImportError, AttributeError):
        return comfy.ldm.common_dit.rms_norm(x) * (1 + scale) + shift


def _guide(pos, neg, scale, alpha, tau):
    guided = pos * scale - neg * (scale - 1.0)
    norm_pos = torch.norm(pos, p=1, dim=-1, keepdim=True).clamp_min(1e-6)
    norm_guided = torch.norm(guided, p=1, dim=-1, keepdim=True).clamp_min(1e-6)
    ratio = norm_guided / norm_pos
    guided = guided * (torch.clamp(ratio, max=tau) / ratio)
    return guided * alpha + pos * (1.0 - alpha)


def _negative_context(nag, like):
    """The negative prompt prepared exactly like the positive one (extra_conds +
    _prepare_context), once per device/dtype."""
    key = (like.device, like.dtype)
    if key not in nag["cache"]:
        dm = nag["model"]
        ctx = dm.preprocess_text_embeds(nag["cond"].to(device=like.device, dtype=like.dtype))
        vx = torch.zeros(1, 1, dm.inner_dim, device=like.device, dtype=like.dtype)
        ax = torch.zeros(1, 1, dm.audio_inner_dim, device=like.device, dtype=like.dtype)
        (v_ctx, _a_ctx), _ = dm._prepare_context(ctx, 1, [vx, ax])
        nag["cache"][key] = v_ctx
    return nag["cache"][key]


_original_text_xattn = _av.BasicAVTransformerBlock._apply_text_cross_attention


def _text_xattn(self, x, context, attn, scale_shift_table, prompt_scale_shift_table,
                timestep, prompt_timestep, attention_mask, transformer_options):
    nag = (transformer_options or {}).get(_NAG_KEY)
    # Only the video prompt, and only the single cfg-1 pass (batch 1).
    if nag is None or attn is not self.attn2 or x.shape[0] != 1:
        return _original_text_xattn(self, x, context, attn, scale_shift_table, prompt_scale_shift_table,
                                    timestep, prompt_timestep, attention_mask, transformer_options)
    negative = _negative_context(nag, x)
    if self.cross_attention_adaln:
        shift_q, scale_q, gate = self.get_ada_values(scale_shift_table, x.shape[0], timestep, slice(6, 9))
        shift_kv, scale_kv = (
            prompt_scale_shift_table[None, None].to(device=x.device, dtype=x.dtype)
            + prompt_timestep.reshape(x.shape[0], prompt_timestep.shape[1], 2, -1)
        ).unbind(dim=2)
        attn_input = _rms_adaln(x, scale_q, shift_q)
        positive = context * (1 + scale_kv) + shift_kv
        negative = negative * (1 + scale_kv) + shift_kv
    else:
        gate = None
        attn_input = comfy.ldm.common_dit.rms_norm(x)
        positive = context
    q = attn.q_norm(attn.to_q(attn_input))
    out_pos = _attend(attn, q, positive, attention_mask, transformer_options)
    out_neg = _attend(attn, q, negative, None, transformer_options)
    out = _guide(out_pos, out_neg, nag["scale"], nag["alpha"], nag["tau"])
    del out_pos, out_neg
    if attn.to_gate_logits is not None:
        b, t, _ = out.shape
        gates = 2.0 * torch.sigmoid(attn.to_gate_logits(attn_input))
        out = (out.view(b, t, attn.heads, attn.dim_head) * gates.unsqueeze(-1)).view(b, t, attn.heads * attn.dim_head)
    out = attn.to_out(out)
    return out * gate if gate is not None else out


_av.BasicAVTransformerBlock._apply_text_cross_attention = _text_xattn


class _NagState(dict):
    """Model clones copy their options dict by dict: keep one shared state (it holds the
    diffusion model, which must never be copied)."""

    def __deepcopy__(self, memo):
        return self

    def copy(self):
        return self


class StrixLTXNAG:
    """Model in, model out: put it between the checkpoint and the guiders."""

    @classmethod
    def INPUT_TYPES(cls):
        return {"required": {
            "model": ("MODEL",),
            "negative": ("CONDITIONING",),
            "nag_scale": ("FLOAT", {"default": 11.0, "min": 1.0, "max": 100.0, "step": 0.1}),
            "nag_alpha": ("FLOAT", {"default": 0.25, "min": 0.0, "max": 1.0, "step": 0.01}),
            "nag_tau": ("FLOAT", {"default": 2.5, "min": 1.0, "max": 10.0, "step": 0.01}),
        }}

    RETURN_TYPES = ("MODEL",)
    FUNCTION = "patch"
    CATEGORY = "strix"

    def patch(self, model, negative, nag_scale, nag_alpha, nag_tau):
        m = model.clone()
        options = dict(m.model_options.get("transformer_options", {}))
        options[_NAG_KEY] = _NagState({
            "model": m.get_model_object("diffusion_model"),
            "cond": negative[0][0],
            "scale": nag_scale, "alpha": nag_alpha, "tau": nag_tau,
            "cache": {},
        })
        m.model_options["transformer_options"] = options
        return (m,)


NODE_CLASS_MAPPINGS = {"StrixLTXNAG": StrixLTXNAG}
NODE_DISPLAY_NAME_MAPPINGS = {"StrixLTXNAG": "Strix LTX NAG (negative prompt at cfg 1)"}
