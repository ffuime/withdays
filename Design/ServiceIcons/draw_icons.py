import sys
from PIL import Image, ImageDraw, ImageFilter

S = 1024


def hex_rgb(value):
    value = value.lstrip('#')
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


def gradient(c0, c1, box=(0, 0, S, S)):
    x0, y0, x1, y1 = box
    a, b = hex_rgb(c0), hex_rgb(c1)
    image = Image.new('RGB', (S, S))
    pixels = image.load()
    span = (x1 - x0) + (y1 - y0)
    for y in range(S):
        for x in range(S):
            t = min(1, max(0, ((x - x0) + (y - y0)) / span))
            pixels[x, y] = tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))
    return image


def mask(draw_fn):
    m = Image.new('L', (S, S), 0)
    draw_fn(ImageDraw.Draw(m))
    return m


def render(spec, out):
    image = gradient(spec['bg'][0], spec['bg'][1]).convert('RGBA')
    white = Image.new('RGBA', (S, S), (255, 255, 255, 255))
    for cx, cy, r, alpha in [(900, 140, 240, 0.10), (90, 930, 250, 0.09)]:
        m = mask(lambda d: d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=round(255 * alpha)))
        image.paste(white, (0, 0), m)
    back = Image.new('L', (S, S), 0)
    bx, by, bw, bh = spec['back']
    ImageDraw.Draw(back).rounded_rectangle((bx, by, bx + bw, by + bh), 90, fill=round(255 * 0.36))
    back = back.rotate(-9, resample=Image.BICUBIC, center=(bx + bw / 2, by + bh / 2))
    image.paste(white, (0, 0), back)
    tx, ty, tw, th, rx = spec['tile']
    tile_mask = mask(lambda d: d.rounded_rectangle((tx, ty, tx + tw, ty + th), rx, fill=255))
    shadow = Image.new('RGBA', (S, S), hex_rgb(spec['shadow']) + (0,))
    shadow_mask = tile_mask.transform((S, S), Image.AFFINE, (1, 0, 0, 0, 1, -22)).filter(ImageFilter.GaussianBlur(30))
    shadow.putalpha(shadow_mask.point(lambda v: round(v * 0.28)))
    image = Image.alpha_composite(image, shadow)
    paper = gradient('#FFFFFF', '#ECEEF8', (0, ty, 0, ty + th)).convert('RGBA')
    paper_vertical = Image.new('RGBA', (S, S))
    for y in range(S):
        t = min(1, max(0, (y - ty) / th))
        a, b = hex_rgb('#FFFFFF'), hex_rgb('#ECEEF8')
        ImageDraw.Draw(paper_vertical).line((0, y, S, y), fill=tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3)) + (255,))
    image.paste(paper_vertical, (0, 0), tile_mask)
    glyph = gradient(spec['glyph'][0], spec['glyph'][1], (200, 300, 824, 800)).convert('RGBA')
    glyph_mask = mask(spec['draw'])
    image.paste(glyph, (0, 0), glyph_mask)
    image.convert('RGB').resize((360, 360), Image.LANCZOS).save(out)


def daito(d):
    tx, ty, tw, th = 200, 236, 624, 600
    d.rounded_rectangle((tx, ty, tx + tw, ty + 170), 120, fill=255)
    d.rectangle((tx, ty + 100, tx + tw, ty + 170), fill=255)
    for x in (340, 684):
        d.rounded_rectangle((x - 29, ty - 54, x + 29, ty + 60), 29, fill=255)
    cell = 86
    gap = 46
    left = tx + (tw - (cell * 4 + gap * 3)) / 2
    top = ty + 220
    for row in range(3):
        for col in range(4):
            if row == 0 and col == 0:
                continue
            x = left + col * (cell + gap)
            y = top + row * (cell + gap - 8)
            d.rounded_rectangle((x, y, x + cell, y + cell * 0.82), 24, fill=255)


def noto(d):
    for i, y in enumerate((400, 530, 660)):
        if i == 0:
            d.ellipse((300, y - 46, 392, y + 46), fill=255)
            d.line((322, y + 2, 340, y + 22), fill=0, width=20)
            d.line((340, y + 22, 372, y - 18), fill=0, width=20)
        else:
            d.ellipse((300, y - 46, 392, y + 46), outline=255, width=24)
        right = 640 if i != 2 else 560
        d.line((450, y, right, y), fill=255, width=58)
        d.ellipse((450 - 29, y - 29, 450 + 29, y + 29), fill=255)
        d.ellipse((right - 29, y - 29, right + 29, y + 29), fill=255)


def lirio(d):
    def bar(y, x0, x1, w, alpha):
        d.line((x0, y, x1, y), fill=alpha, width=w)
        d.ellipse((x0 - w / 2, y - w / 2, x0 + w / 2, y + w / 2), fill=alpha)
        d.ellipse((x1 - w / 2, y - w / 2, x1 + w / 2, y + w / 2), fill=alpha)
    bar(400, 320, 500, 42, 110)
    bar(520, 320, 690, 66, 255)
    bar(640, 320, 600, 42, 110)
    bar(740, 320, 470, 42, 110)
    d.ellipse((566, 370, 638, 430), fill=255)
    d.rounded_rectangle((618, 290, 642, 402), 12, fill=255)
    d.polygon([(630, 290), (690, 316), (690, 346), (630, 322)], fill=255)


def fulicc(d):
    size, gap = 104, 28
    x0, y0 = 300, 372
    for row in range(3):
        for col in range(3):
            x = x0 + col * (size + gap)
            y = y0 + row * (size + gap)
            lit = row == 1 and col == 1
            d.rounded_rectangle((x, y, x + size, y + size), 26, fill=255 if lit else 110)
    cx = x0 + size + gap + size / 2
    top = y0 + size + gap
    d.polygon([(cx, top - 96), (cx - 34, top - 50), (cx + 34, top - 50)], fill=255)
    d.line((cx, top - 54, cx, top - 6), fill=255, width=22)


specs = {
    'Daito': {'bg': ('#FF8A80', '#E8384F'), 'glyph': ('#FF6B6B', '#D92D4C'), 'shadow': '#7A0018', 'back': (360, 170, 460, 560), 'tile': (200, 236, 624, 600, 120), 'draw': daito},
    'Lirio': {'bg': ('#D58CFF', '#7A3CF0'), 'glyph': ('#B76BFF', '#6A2BE0'), 'shadow': '#3A0A7A', 'back': (360, 170, 460, 600), 'tile': (224, 230, 520, 640, 96), 'draw': lirio},
    'Fulicc': {'bg': ('#7FD6FF', '#3A6BF0'), 'glyph': ('#5FB8FF', '#2F55E0'), 'shadow': '#0B2A7A', 'back': (360, 170, 460, 600), 'tile': (224, 230, 520, 640, 96), 'draw': fulicc},
    'Noto': {'bg': ('#FFE66D', '#FFB300'), 'glyph': ('#FFC21A', '#F29400'), 'shadow': '#8A5A00', 'back': (360, 170, 460, 600), 'tile': (224, 230, 520, 640, 96), 'draw': noto},
}

for name in sys.argv[2:]:
    render(specs[name], f'{sys.argv[1]}/ServiceIcon{name}.png')
    print('drew', name)
