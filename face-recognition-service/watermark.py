"""Vista previa con marca de agua para las fotos de eventos (informe 15/12).

La foto original solo se entrega después de la compra o de usar la cortesía. Para buscar y
elegir, el atleta ve esta copia reducida con la marca «3buk · AMOSTRA» (sin acentos: la fuente incluida no los tiene) repetida en diagonal.
"""
import io

from PIL import Image, ImageDraw, ImageFont, ImageOps

MAX_SIDE = 1080
QUALITY = 72
TEXT = "3buk · AMOSTRA"


def _font(size: int) -> ImageFont.ImageFont:
    try:
        return ImageFont.load_default(size=size)
    except TypeError:  # Pillow antiguo sin tamaño
        return ImageFont.load_default()


def make_preview(image_bytes: bytes) -> bytes:
    img = Image.open(io.BytesIO(image_bytes))
    img = ImageOps.exif_transpose(img)  # foto derecha aunque venga girada en EXIF
    img = img.convert("RGB")
    img.thumbnail((MAX_SIDE, MAX_SIDE), Image.LANCZOS)
    w, h = img.size

    # Capa de texto repetido, girada 30°, del doble del tamaño para cubrir las esquinas.
    size = max(18, int(min(w, h) * 0.075))
    font = _font(size)
    side = int((w * w + h * h) ** 0.5) + size * 4
    layer = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    left, top, right, bottom = draw.textbbox((0, 0), TEXT, font=font)
    tw, th = right - left, bottom - top
    step_x, step_y = int(tw * 1.5), int(th * 3.2)
    for row, y in enumerate(range(0, side, step_y)):
        offset = (row % 2) * (step_x // 2)
        for x in range(-step_x + offset, side, step_x):
            draw.text((x + 2, y + 2), TEXT, font=font, fill=(0, 0, 0, 70))
            draw.text((x, y), TEXT, font=font, fill=(255, 255, 255, 95))
    layer = layer.rotate(30, resample=Image.BICUBIC)
    cx, cy = (side - w) // 2, (side - h) // 2
    layer = layer.crop((cx, cy, cx + w, cy + h))

    base = img.convert("RGBA")
    base.alpha_composite(layer)

    # Franja inferior con el aviso de compra.
    band_h = max(28, int(h * 0.06))
    band = Image.new("RGBA", (w, band_h), (0, 0, 0, 150))
    base.alpha_composite(band, (0, h - band_h))
    bfont = _font(int(band_h * 0.5))
    note = "Amostra · a foto original sai sem marca depois da compra"
    bl, bt, br, bb = ImageDraw.Draw(base).textbbox((0, 0), note, font=bfont)
    if br - bl > w - 16:
        note = "Amostra 3buk"
        bl, bt, br, bb = ImageDraw.Draw(base).textbbox((0, 0), note, font=bfont)
    ImageDraw.Draw(base).text(((w - (br - bl)) // 2, h - band_h + (band_h - (bb - bt)) // 2 - bt), note, font=bfont, fill=(255, 255, 255, 235))

    out = io.BytesIO()
    base.convert("RGB").save(out, "JPEG", quality=QUALITY, optimize=False, progressive=True)
    return out.getvalue()
