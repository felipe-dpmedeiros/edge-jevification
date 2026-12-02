"""Referência PyTorch do Jeveration com PESOS ALEATÓRIOS, para testar o motor C++ (native/lumenjev) parte por parte.

Os módulos são cópias fiéis do código do paper (github.com/Carol-lyh/Jeveration: jeveration/heads.py, model.py,
tokenizer.py e third_party/tatitok/.../blocks.py), com profundidade reduzida para o arquivo caber em ~0.5 GB:
cabeça com 2 blocos (de 8), decodificador com 3 camadas (de 24), texto do CLIP com 2 camadas (de 12). O código de cada
camada é o mesmo; a paridade numérica de uma camada vale para as outras.

Uso (precisa de torch e open_clip):
  python tools/jev_ref_export.py <saida.gguf> [--dtype f32|f16|q8_0]
Depois: native/build-jev-host/jev_test <saida.gguf>
"""
import argparse
import math
import os
import sys
import types
from collections import OrderedDict

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F
from einops.layers.torch import Rearrange

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from jev_gguf import JevWriter  # noqa: E402

CODE_DIM, N_CODES, CODEBOOK, HIDDEN = 64, 128, 8192, 2560
HEAD_WIDTH, HEAD_HEADS, COND_DIM, TIME_DIM = 2048, 16, 512, 256


# ---- heads.py (cópia) ---------------------------------------------------------------------------------------------------
def sinusoid(t, dim):
    half = dim // 2
    freqs = torch.exp(-math.log(10000.0) * torch.arange(half, device=t.device, dtype=torch.float32) / half)
    ang = t.float()[:, None] * freqs[None]
    return torch.cat([torch.sin(ang), torch.cos(ang)], dim=1)


class TimeMLP(nn.Module):
    def __init__(self, hidden, dim=TIME_DIM):
        super().__init__()
        self.dim = dim
        self.net = nn.Sequential(nn.Linear(dim, hidden), nn.SiLU(), nn.Linear(hidden, hidden))

    def forward(self, t):
        return self.net(sinusoid(t, self.dim))


class CondEmbed(nn.Module):
    def __init__(self, dim=COND_DIM, freq=TIME_DIM):
        super().__init__()
        self.freq = freq
        self.net = nn.Sequential(nn.Linear(5 * freq, dim), nn.SiLU(), nn.Linear(dim, dim))

    def forward(self, t):
        zero, one = torch.zeros_like(t), torch.ones_like(t)
        return self.net(torch.cat([sinusoid(p, self.freq) for p in (t, zero, zero, zero, one)], 1))


class HeadBlock(nn.Module):
    def __init__(self, width, heads, cdim, mlp_ratio=4):
        super().__init__()
        self.heads = heads
        self.n1 = nn.LayerNorm(width, elementwise_affine=False, eps=1e-6)
        self.qkv = nn.Linear(width, 3 * width)
        self.proj = nn.Linear(width, width)
        self.n2 = nn.LayerNorm(width, elementwise_affine=False, eps=1e-6)
        self.mlp = nn.Sequential(nn.Linear(width, mlp_ratio * width), nn.GELU(approximate="tanh"), nn.Linear(mlp_ratio * width, width))
        self.ada = nn.Linear(cdim, 6 * width)

    def forward(self, x, c):
        b, n, w = x.shape
        sh1, sc1, g1, sh2, sc2, g2 = self.ada(F.silu(c)).unsqueeze(1).chunk(6, dim=-1)
        h = self.n1(x) * (1 + sc1) + sh1
        q, k, v = self.qkv(h).view(b, n, 3, self.heads, w // self.heads).permute(2, 0, 3, 1, 4)
        a = F.scaled_dot_product_attention(q, k, v)
        x = x + g1 * self.proj(a.transpose(1, 2).reshape(b, n, w))
        h = self.n2(x) * (1 + sc2) + sh2
        return x + g2 * self.mlp(h)


class ImageHead(nn.Module):
    def __init__(self, in_dim, code_dim=CODE_DIM, n_tok=N_CODES, width=HEAD_WIDTH, depth=8, heads=HEAD_HEADS, cdim=COND_DIM):
        super().__init__()
        self.inp = nn.Linear(in_dim, width)
        self.zin = nn.Linear(code_dim, width)
        self.pos = nn.Parameter(torch.zeros(n_tok, width))
        self.blocks = nn.ModuleList([HeadBlock(width, heads, cdim) for _ in range(depth)])
        self.nf = nn.LayerNorm(width, elementwise_affine=False, eps=1e-6)
        self.ada_f = nn.Linear(cdim, 2 * width)
        self.out = nn.Linear(width, code_dim)

    def forward(self, hq, state, c):
        x = self.inp(hq) + self.zin(state) + self.pos
        for blk in self.blocks:
            x = blk(x, c)
        sh, sc = self.ada_f(F.silu(c)).unsqueeze(1).chunk(2, dim=-1)
        u = self.nf(x) * (1 + sc) + sh
        return self.out(u), u


# ---- blocks.py (cópia, só o caminho do decodificador de texto com pixels diretos) ----------------------------------------
class ResidualAttentionBlock(nn.Module):
    def __init__(self, d_model, n_head, mlp_ratio=4.0, act_layer=nn.GELU, norm_layer=nn.LayerNorm):
        super().__init__()
        self.ln_1 = norm_layer(d_model)
        self.attn = nn.MultiheadAttention(d_model, n_head)
        self.mlp_ratio = mlp_ratio
        if mlp_ratio > 0:
            self.ln_2 = norm_layer(d_model)
            mlp_width = int(d_model * mlp_ratio)
            self.mlp = nn.Sequential(OrderedDict([("c_fc", nn.Linear(d_model, mlp_width)), ("gelu", act_layer()), ("c_proj", nn.Linear(mlp_width, d_model))]))

    def attention(self, x):
        return self.attn(x, x, x, need_weights=False)[0]

    def forward(self, x):
        x = x + self.attention(x=self.ln_1(x))
        if self.mlp_ratio > 0:
            x = x + self.mlp(self.ln_2(x))
        return x


def _expand_token(token, batch_size):
    return token.unsqueeze(0).expand(batch_size, -1, -1)


class TATiTokDecoder(nn.Module):
    """TiTokDecoder (is_legacy=False) + TATiTokDecoder.forward, largura 1024 / 16 cabeças, camadas reduzidas"""

    def __init__(self, num_layers):
        super().__init__()
        self.image_size, self.patch_size = 512, 16
        self.grid_size = self.image_size // self.patch_size
        self.num_latent_tokens, self.token_size = N_CODES, CODE_DIM
        self.width, self.num_layers, self.num_heads = 1024, num_layers, 16
        self.decoder_embed = nn.Linear(self.token_size, self.width, bias=True)
        scale = self.width ** -0.5
        self.class_embedding = nn.Parameter(scale * torch.randn(1, self.width))
        self.positional_embedding = nn.Parameter(scale * torch.randn(self.grid_size ** 2 + 1, self.width))
        self.mask_token = nn.Parameter(scale * torch.randn(1, 1, self.width))
        self.latent_token_positional_embedding = nn.Parameter(scale * torch.randn(self.num_latent_tokens, self.width))
        self.ln_pre = nn.LayerNorm(self.width)
        self.transformer = nn.ModuleList([ResidualAttentionBlock(self.width, self.num_heads, mlp_ratio=4.0) for _ in range(num_layers)])
        self.ln_post = nn.LayerNorm(self.width)
        self.ffn = nn.Sequential(nn.Conv2d(self.width, self.patch_size * self.patch_size * 3, 1, padding=0, bias=True),
                                 Rearrange('b (p1 p2 c) h w -> b c (h p1) (w p2)', p1=self.patch_size, p2=self.patch_size))
        self.conv_out = nn.Conv2d(3, 3, 3, padding=1, bias=True)
        self.text_guidance_proj = nn.Linear(768, self.width)
        self.text_guidance_positional_embedding = nn.Parameter(scale * torch.randn(77, self.width))

    def forward(self, z_quantized, text_guidance):
        N, C, H, W = z_quantized.shape
        x = z_quantized.reshape(N, C * H, W).permute(0, 2, 1)
        x = self.decoder_embed(x)
        batchsize, seq_len, _ = x.shape
        mask_tokens = self.mask_token.repeat(batchsize, self.grid_size ** 2, 1).to(x.dtype)
        mask_tokens = torch.cat([_expand_token(self.class_embedding, mask_tokens.shape[0]).to(mask_tokens.dtype), mask_tokens], dim=1)
        mask_tokens = mask_tokens + self.positional_embedding.to(mask_tokens.dtype)
        x = x + self.latent_token_positional_embedding[:seq_len]
        x = torch.cat([mask_tokens, x], dim=1)
        text_guidance = self.text_guidance_proj(text_guidance)
        text_guidance = text_guidance + self.text_guidance_positional_embedding
        x = torch.cat([x, text_guidance], dim=1)
        x = self.ln_pre(x)
        x = x.permute(1, 0, 2)
        for i in range(self.num_layers):
            x = self.transformer[i](x)
        x = x.permute(1, 0, 2)
        x = x[:, 1:1 + self.grid_size ** 2]
        x = self.ln_post(x)
        x = x.permute(0, 2, 1).reshape(batchsize, self.width, self.grid_size, self.grid_size)
        x = self.ffn(x.contiguous())
        return self.conv_out(x)


class SourceDecoder(TATiTokDecoder):
    """jeveration/tokenizer.py::SourceDecoder (edição): o decodificador com um ramo que lê a imagem de origem"""

    def __init__(self, num_layers, n_tasks=4, gate_every=4):
        super().__init__(num_layers)
        self.cond_gate_every = gate_every
        self.cond_in = nn.Sequential(nn.Conv2d(3, 64, 3, 2, 1), nn.GELU(), nn.Conv2d(64, 128, 3, 2, 1), nn.GELU(),
                                     nn.Conv2d(128, 256, 3, 2, 1), nn.GELU(), nn.Conv2d(256, self.width, 2, 2))
        self.cond_task = nn.Embedding(n_tasks + 1, self.width)
        gates = nn.ModuleList()
        for _ in range(len(range(gate_every - 1, self.num_layers, gate_every))):
            m = nn.Module()
            m.gx, m.gc, m.proj = nn.Linear(self.width, 1), nn.Linear(self.width, 1), nn.Linear(self.width, self.width)
            gates.append(m)
        self.cond_gates = gates

    def forward(self, z_quantized, text_guidance, cond, task):
        n, c, h, w = z_quantized.shape
        x = self.decoder_embed(z_quantized.reshape(n, c * h, w).permute(0, 2, 1))
        seq_len = x.shape[1]
        mask_tokens = self.mask_token.repeat(n, self.grid_size ** 2, 1).to(x.dtype)
        ce = self.cond_in(cond.to(self.cond_task.weight.dtype).contiguous()).flatten(2).transpose(1, 2)
        ce = (ce + self.cond_task(task).unsqueeze(1)).transpose(0, 1)
        cls = self.class_embedding.unsqueeze(0).expand(n, -1, -1).to(mask_tokens.dtype)
        mask_tokens = torch.cat([cls, mask_tokens], dim=1)
        mask_tokens = mask_tokens + self.positional_embedding.to(mask_tokens.dtype)
        x = x + self.latent_token_positional_embedding[:seq_len]
        x = torch.cat([mask_tokens, x], dim=1)
        tg = self.text_guidance_proj(text_guidance) + self.text_guidance_positional_embedding
        x = self.ln_pre(torch.cat([x, tg], dim=1)).permute(1, 0, 2)
        g2, k = self.grid_size ** 2, 0
        for i in range(self.num_layers):
            x_in = x
            x = self.transformer[i](x)
            if (i + 1) % self.cond_gate_every == 0:
                m = self.cond_gates[k]
                k += 1
                sx = torch.sigmoid(m.gx(x_in[1:1 + g2]))
                sc = torch.sigmoid(m.gc(ce))
                hq = x[1:1 + g2] * (1 - sx) + sc * m.proj(ce)
                x = torch.cat([x[:1], hq.to(x.dtype), x[1 + g2:]], 0)
        x = self.ln_post(x.permute(1, 0, 2)[:, 1:1 + g2])
        x = x.permute(0, 2, 1).reshape(n, self.width, self.grid_size, self.grid_size)
        return self.conv_out(self.ffn(x.contiguous()))


# ---- aleatoriedade controlada -------------------------------------------------------------------------------------------
def randomize(model, gen):
    """tira os parâmetros do valor de inicialização (muitos são zero ou fixos) sem estourar as ativações"""
    for m in model.modules():
        if isinstance(m, nn.LayerNorm) and m.elementwise_affine:
            m.weight.data = 1 + 0.1 * torch.randn(m.weight.shape, generator=gen)
            m.bias.data = 0.1 * torch.randn(m.bias.shape, generator=gen)
    for n, p in model.named_parameters():
        if n.endswith("bias") and p.dim() == 1 and "ln_" not in n and "norm" not in n:
            p.data = 0.05 * torch.randn(p.shape, generator=gen)
        elif p.dim() <= 3 and "weight" not in n and "bias" not in n:   # embeddings e posições
            p.data = 0.2 * torch.randn(p.shape, generator=gen)


def write_synthetic(d, gen, z_in, z_pos, mask_emb, lat_mean, lat_std, t_mlp, h_mlp, cond, head, code_head, code_wide, dec, clip, codebook):
    """checkpoint sintético com os nomes e formas do oficial (LoRA de 4 camadas: 3 lineares e 1 de atenção completa)"""
    from safetensors.torch import save_file
    os.makedirs(d, exist_ok=True)
    ema = OrderedDict()
    ema["z_pos"] = z_pos.data; ema["mask_emb"] = mask_emb
    for pre, mod in (("z_in", z_in), ("code_head", code_head), ("code_wide", code_wide), ("t_mlp", t_mlp), ("h_mlp", h_mlp), ("cond", cond), ("head", head)):
        for k, v in mod.state_dict().items():
            ema[f"{pre}.{k}"] = v
    r = 256

    def lora(mod, i_dim, o_dim):
        ema[f"lm.layers.{L}.{mod}.lora_A"] = 0.02 * torch.randn(r, i_dim, generator=gen)
        ema[f"lm.layers.{L}.{mod}.lora_B"] = 0.02 * torch.randn(o_dim, r, generator=gen)
    for L in range(4):
        if L % 4 != 3:
            lora("linear_attn.in_proj_qkv", 2560, 8192); lora("linear_attn.in_proj_z", 2560, 4096); lora("linear_attn.out_proj", 4096, 2560)
        else:
            lora("self_attn.q_proj", 2560, 8192); lora("self_attn.k_proj", 2560, 1024); lora("self_attn.v_proj", 2560, 1024); lora("self_attn.o_proj", 4096, 2560)
        lora("mlp.gate_proj", 2560, 9216); lora("mlp.up_proj", 2560, 9216); lora("mlp.down_proj", 9216, 2560)
    torch.save({"ema": ema, "lat_mean": lat_mean, "lat_std": lat_std}, os.path.join(d, "syn-jeveration.pt"))
    torch.save({"ema_plain": OrderedDict(dec.state_dict())}, os.path.join(d, "syn-decoder512.pt"))
    save_file({"quantize.embedding.weight": codebook.contiguous()}, os.path.join(d, "syn-tatitok.safetensors"))
    cl = {k: v.contiguous() for k, v in clip.state_dict().items() if k.split(".")[0] in ("token_embedding", "positional_embedding", "transformer", "ln_final")}
    save_file(cl, os.path.join(d, "syn-clip.safetensors"))
    print(f"checkpoint sintético em {d}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--dtype", default="f16", choices=["f32", "f16", "q8_0"])
    ap.add_argument("--head-depth", type=int, default=2)
    ap.add_argument("--dec-layers", type=int, default=3)
    ap.add_argument("--clip-layers", type=int, default=2)
    ap.add_argument("--gate-every", type=int, default=2, help="ramo da edição: comporta a cada N camadas (o paper usa 4 com 24 camadas)")
    ap.add_argument("--synthetic-dir", default="", help="também grava um checkpoint sintético no formato oficial (jeveration.pt, decoder512.pt, codebook e CLIP em safetensors) para testar o conversor")
    a = ap.parse_args()
    import open_clip

    torch.manual_seed(1234)
    gen = torch.Generator().manual_seed(99)
    torch.set_grad_enabled(False)

    # ---- módulos ----
    z_in = nn.Linear(CODE_DIM, HIDDEN)
    z_pos = nn.Parameter(0.1 * torch.randn(N_CODES, HIDDEN, generator=gen))
    t_mlp, h_mlp, cond = TimeMLP(HIDDEN), TimeMLP(HIDDEN), CondEmbed()
    head = ImageHead(HIDDEN, depth=a.head_depth)
    code_head, code_wide = nn.Linear(CODE_DIM, CODEBOOK), nn.Linear(HEAD_WIDTH, CODEBOOK)
    dec = TATiTokDecoder(a.dec_layers)
    clip = open_clip.create_model("ViT-L-14-336", pretrained=None, force_quick_gelu=True)
    del clip.visual
    clip.transformer.resblocks = clip.transformer.resblocks[:a.clip_layers]
    clip.transformer.batch_first = False
    mods = nn.ModuleDict(dict(z_in=z_in, t_mlp=t_mlp, h_mlp=h_mlp, cond=cond, head=head, code_head=code_head, code_wide=code_wide, dec=dec))
    for mod in (mods, clip):
        randomize(mod, gen)
    mask_emb = 0.3 * torch.randn(CODE_DIM, generator=gen)
    lat_mean = 0.2 * torch.randn(CODE_DIM, generator=gen)
    lat_std = 0.5 + torch.rand(CODE_DIM, generator=gen)
    codebook = 0.5 * torch.randn(CODEBOOK, CODE_DIM, generator=gen)
    for m in mods.values():
        m.eval()
    clip.eval()

    # ---- entradas e referência ----
    prompts = ["A lone pine tree on a small island in a calm lake at dawn.",
               "An oil painting of sunflowers in a blue ceramic vase",
               "photo of a CAT, don't move! It's 3 o'clock; they'll 've gone... 12345",
               "Um gato preto sentado numa janela, luz da manhã (café & pão) — ação, coração, pingüim",
               "  multiple   spaces\tand\nnewlines  ",
               "a very long prompt " * 30]
    tok = open_clip.get_tokenizer("ViT-L-14-336")
    ids = tok(prompts).int()                                    # [n, 77]

    def text_guidance(i):
        x = clip.token_embedding(i.long()) + clip.positional_embedding
        x = clip.transformer(x.permute(1, 0, 2), attn_mask=clip.attn_mask).permute(1, 0, 2)
        return clip.ln_final(x)

    clip_out = text_guidance(ids[:2])                           # [2, 77, 768]

    t = torch.tensor([0.55])
    state = torch.randn(1, N_CODES, CODE_DIM, generator=gen)
    hq = 2.0 * torch.randn(1, N_CODES, HIDDEN, generator=gen)
    tc = (t_mlp(t) + h_mlp(torch.zeros_like(t)))[:, None]
    c = cond(t)
    tail = z_in(state) + z_pos + tc
    proj, u = head(hq, state, c)
    logits = code_head(proj) + code_wide(u)

    codes = torch.randint(0, CODEBOOK, (N_CODES,), generator=gen)
    zq = codebook[codes].float().permute(1, 0).unsqueeze(0).unsqueeze(2)      # [1, 64, 1, 128]
    tg = clip_out[:1]
    image = dec(zq, tg)[0].permute(1, 2, 0).contiguous()                       # [512, 512, 3]

    # ---- edição: o mesmo decodificador com o ramo da origem (pesos do ramo aleatórios, comportas a cada --gate-every) ----
    sdec = SourceDecoder(a.dec_layers, gate_every=a.gate_every)
    sdec.load_state_dict(dec.state_dict(), strict=False)
    for n_, p_ in sdec.named_parameters():
        if n_.startswith("cond_") and n_.endswith("bias"):
            p_.data = 0.05 * torch.randn(p_.shape, generator=gen)
    sdec.eval()
    yy, xx = torch.meshgrid(torch.arange(512), torch.arange(512), indexing="ij")
    src_rgb = torch.stack([(xx * 255 // 511), (yy * 255 // 511), ((xx + yy) % 256)], -1)
    src_rgb = (src_rgb + torch.randint(0, 40, (512, 512, 3), generator=gen)).clamp(0, 255).to(torch.uint8)   # [512, 512, 3]
    src_task = 4
    cond_img = src_rgb.permute(2, 0, 1).float().div(255).unsqueeze(0)
    image_src = sdec(zq, tg, cond_img, torch.tensor([src_task]))[0].permute(1, 2, 0).contiguous()
    print(f"edição: imagem std {image_src.std():.3f}, difere da sem origem em {(image_src - image).abs().mean():.3f} (média abs)")
    print(f"saídas: clip {tuple(clip_out.shape)} std {clip_out.std():.3f} | logits std {logits.std():.3f} | imagem std {image.std():.3f} min {image.min():.2f} max {image.max():.2f}")

    if a.synthetic_dir:
        write_synthetic(a.synthetic_dir, gen, z_in, z_pos, mask_emb, lat_mean, lat_std, t_mlp, h_mlp, cond, head, code_head, code_wide, dec, clip, codebook)

    # ---- GGUF ----
    w = JevWriter(a.out, dtype=a.dtype)
    w.kv_int("jev.head.depth", a.head_depth)
    w.kv_int("jev.dec.layers", a.dec_layers)
    w.kv_int("jev.clip.layers", a.clip_layers)
    w.kv_strs("test.prompts", prompts)

    def np_(x): return x.detach().cpu().numpy()

    def put_sd(prefix, module, rename=lambda k: k):
        for k, v in module.state_dict().items():
            name = prefix + rename(k)
            force = "f32" if any(s in name for s in ("pos", "class_embedding", "mask_token", "conv_out")) else ("f16" if "token_embedding" in name else None)
            arr = np_(v)
            if "ffn.weight" in name:
                arr = arr.reshape(arr.shape[0], arr.shape[1])                    # conv 1x1 -> matriz
            if name.endswith("mask_token"):
                arr = arr.reshape(-1)
            w.put(name, arr, force)

    w.put("gen.z_in.weight", np_(z_in.weight)); w.put("gen.z_in.bias", np_(z_in.bias))
    w.put("gen.z_pos", np_(z_pos), "f32"); w.put("gen.mask_emb", np_(mask_emb))
    w.put("gen.lat_mean", np_(lat_mean)); w.put("gen.lat_std", np_(lat_std)); w.put("gen.codebook", np_(codebook), "f32")
    put_sd("gen.t_mlp.", t_mlp, lambda k: k.replace("net.", ""))
    put_sd("gen.h_mlp.", h_mlp, lambda k: k.replace("net.", ""))
    put_sd("gen.cond.", cond, lambda k: k.replace("net.", ""))
    put_sd("gen.code_head.", code_head); put_sd("gen.code_wide.", code_wide)
    put_sd("head.", head)

    def ren_dec(k):
        k = k.replace("transformer.", "blocks.").replace("latent_token_positional_embedding", "latent_pos")
        k = k.replace("text_guidance_positional_embedding", "text_pos").replace("text_guidance_proj", "text_proj")
        return k.replace("ffn.0.", "ffn.")
    put_sd("dec.", dec, ren_dec)
    clip_sd = {k: v for k, v in clip.state_dict().items() if k.split(".")[0] in ("token_embedding", "positional_embedding", "transformer", "ln_final")}
    for k, v in clip_sd.items():
        name = "clip." + k.replace("transformer.resblocks.", "blocks.")
        w.put(name, np_(v), "f32" if "positional" in name else ("f16" if "token_embedding" in name else None))

    w.put("test.tok.ids", np_(ids), "i32")
    w.put("test.clip.ids", np_(ids[:2]), "i32")
    w.put("test.clip.out", np_(clip_out), "f32")
    w.put("test.head.hq", np_(hq[0]), "f32"); w.put("test.head.state", np_(state[0]), "f32"); w.put("test.head.t", np_(t), "f32")
    w.put("test.head.tail", np_(tail[0]), "f32"); w.put("test.head.cond", np_(c[0]), "f32"); w.put("test.head.logits", np_(logits[0]), "f32")
    w.put("test.dec.codes", np_(codes.int()), "i32"); w.put("test.dec.text", np_(tg[0]), "f32"); w.put("test.dec.image", np_(image), "f32")
    # ramo da edição com os nomes do conversor (src.*) e a origem como bytes
    w.kv_int("jev.src.gate_every", a.gate_every)
    w.kv_int("jev.src.gates", len(sdec.cond_gates))
    for k_, v_ in sdec.state_dict().items():
        if k_.startswith("cond_"):
            w.put("src." + k_[len("cond_"):], np_(v_), "f16" if k_.endswith("proj.weight") else "f32")
    w.put("test.src.rgb", np_(src_rgb.int()), "i32"); w.put("test.src.task", np_(torch.tensor([src_task]).int()), "i32")
    w.put("test.src.image", np_(image_src), "f32")
    w.close()
    print(f"{a.out}: {w.n} tensores, {os.path.getsize(a.out) / 1e6:.0f} MB")


if __name__ == "__main__":
    main()
