"""Folha de contato das variantes de amostragem do Jeveration (experimento de 2/12/2026).

Lê <pasta>/<id>-s<semente>-<variante>.png e monta uma grade: uma linha por (id, semente), uma coluna por variante.
Uso: python tools/jev_sheet.py <pasta> <saida.jpg> --ids fox,ramen --seeds 0,1 --variants base,t08,r2 [--thumb 256]
"""
import argparse
import os

from PIL import Image, ImageDraw


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("folder")
    ap.add_argument("out")
    ap.add_argument("--ids", required=True)
    ap.add_argument("--seeds", default="0")
    ap.add_argument("--variants", required=True)
    ap.add_argument("--thumb", type=int, default=256)
    a = ap.parse_args()
    ids, seeds, variants = a.ids.split(","), a.seeds.split(","), a.variants.split(",")
    rows = [(i, s) for i in ids for s in seeds]
    t, top, left = a.thumb, 22, 90
    sheet = Image.new("RGB", (left + t * len(variants), top + t * len(rows)), (24, 24, 24))
    d = ImageDraw.Draw(sheet)
    for c, v in enumerate(variants):
        d.text((left + c * t + 6, 5), v, fill=(240, 240, 240))
    for r, (i, s) in enumerate(rows):
        d.text((6, top + r * t + t // 2 - 6), f"{i} s{s}", fill=(240, 240, 240))
        for c, v in enumerate(variants):
            p = os.path.join(a.folder, f"{i}-s{s}-{v}.png")
            if os.path.exists(p):
                sheet.paste(Image.open(p).convert("RGB").resize((t, t), Image.LANCZOS), (left + c * t, top + r * t))
    sheet.save(a.out, quality=90)
    print(a.out, sheet.size)


if __name__ == "__main__":
    main()
