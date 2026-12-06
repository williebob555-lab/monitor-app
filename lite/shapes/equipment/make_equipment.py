#!/usr/bin/env python3
"""Real products in the catalog, as shape files with their own painted
panels (1 px = 1 mm), replacing the generic one-box stand-ins.

Writes lite/shapes/library/<id>.json and lite/app/assets/shape_faces/<id>-*.png.
Bundle with `cd lite/core && UPDATE_SHAPES=1 dart test test/shape_test.dart`.

Sources: dimensions and the list of controls and connectors come from the
maker's or a reviewer's page (see each shape's `sources`). Where a page
gives no positions, the layout is laid out from the product's known
arrangement and the layout source says so in its note. `basis: spec`
describes the size (from the spec sheet), not the panel layout.

Sockets (`ports`) sit exactly where their painted holes are, so a cable
plugs into what you see.

Run: python3 lite/shapes/equipment/make_equipment.py
"""
import json
import os

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.path.join(HERE, '..', 'library')
FACES = os.path.join(HERE, '..', '..', 'app', 'assets', 'shape_faces')
PALETTE = json.load(open(os.path.join(HERE, '..', '..', 'style', 'palette.json')))['ramps']
SEEN = '2026-12-04'


def rgb(ramp, step):
    h = PALETTE[ramp][max(0, min(step, len(PALETTE[ramp]) - 1))]
    return tuple(int(h[i:i + 2], 16) for i in (1, 3, 5)) + (255,)


# A 3 x 5 pixel font for panel legends (cap height 5 mm at 1 px = 1 mm).
FONT = {
    'A': ['010', '101', '111', '101', '101'], 'B': ['110', '101', '110', '101', '110'],
    'C': ['011', '100', '100', '100', '011'], 'D': ['110', '101', '101', '101', '110'],
    'E': ['111', '100', '110', '100', '111'], 'F': ['111', '100', '110', '100', '100'],
    'G': ['011', '100', '101', '101', '011'], 'H': ['101', '101', '111', '101', '101'],
    'I': ['111', '010', '010', '010', '111'], 'K': ['101', '101', '110', '101', '101'],
    'L': ['100', '100', '100', '100', '111'], 'M': ['101', '111', '111', '101', '101'],
    'N': ['110', '101', '101', '101', '101'], 'O': ['010', '101', '101', '101', '010'],
    'P': ['110', '101', '110', '100', '100'], 'R': ['110', '101', '110', '101', '101'],
    'S': ['011', '100', '010', '001', '110'], 'T': ['111', '010', '010', '010', '010'],
    'U': ['101', '101', '101', '101', '111'], 'V': ['101', '101', '101', '101', '010'],
    'W': ['101', '101', '111', '111', '101'], 'X': ['101', '101', '010', '101', '101'],
    'Y': ['101', '101', '010', '010', '010'], 'Z': ['111', '001', '010', '100', '111'],
    '0': ['111', '101', '101', '101', '111'], '1': ['010', '110', '010', '010', '111'],
    '2': ['110', '001', '010', '100', '111'], '3': ['110', '001', '010', '001', '110'],
    '4': ['101', '101', '111', '001', '001'], '5': ['111', '100', '110', '001', '110'],
    '6': ['011', '100', '111', '101', '111'], '8': ['111', '101', '111', '101', '111'],
    '+': ['000', '010', '111', '010', '000'], '-': ['000', '000', '111', '000', '000'],
    ' ': ['000', '000', '000', '000', '000'], '/': ['001', '001', '010', '100', '100'],
    'J': ['001', '001', '001', '101', '010'], 'Q': ['010', '101', '101', '110', '011'],
    '7': ['111', '001', '010', '010', '010'], '9': ['111', '101', '111', '001', '110'],
    '.': ['000', '000', '000', '000', '010'], ':': ['000', '010', '000', '010', '000'],
}


class Panel:
    """One painted face, [w] x [h] mm, origin top-left as you face it."""

    def __init__(self, name, w, h, colour):
        self.name, self.w, self.h = name, int(round(w)), int(round(h))
        self.im = Image.new('RGBA', (self.w, self.h), colour)
        self.d = ImageDraw.Draw(self.im)

    def rect(self, x, y, w, h, c, outline=None):
        self.d.rectangle([x, y, x + w - 1, y + h - 1], fill=c, outline=outline)

    def disc(self, cx, cy, r, c, outline=None):
        self.d.ellipse([cx - r, cy - r, cx + r - 1, cy + r - 1], fill=c, outline=outline)

    def ring(self, cx, cy, r, width, c):
        self.d.ellipse([cx - r, cy - r, cx + r - 1, cy + r - 1], outline=c, width=width)

    def text(self, x, y, s, c, scale=1):
        for ch in s.upper():
            # A missing letter would print as a gap ("MO O" for MOJO): refuse.
            if ch not in FONT:
                raise ValueError(f'no glyph for {ch!r} in {s!r} on {self.name}')
            g = FONT[ch]
            for j, row in enumerate(g):
                for i, bit in enumerate(row):
                    if bit == '1':
                        self.rect(x + i * scale, y + j * scale, scale, scale, c)
            x += 4 * scale

    def text_w(self, s, scale=1):
        return (4 * len(s) - 1) * scale

    # Standard parts, the same size everywhere (the panel pipeline's rule).
    def knob(self, cx, cy, r, body=None, cap=None):
        self.disc(cx, cy, r + 1, rgb('grey', 0))
        self.disc(cx, cy, r, body or rgb('grey', 2))
        self.disc(cx - r // 4, cy - r // 4, max(2, r // 2), cap or rgb('grey', 3))
        self.rect(cx - 1, cy - r + 2, 2, max(3, r // 2), rgb('grey', 11))

    def jack635(self, cx, cy):
        self.disc(cx, cy, 8, rgb('grey', 7))
        self.disc(cx, cy, 6, rgb('grey', 9))
        self.disc(cx, cy, 4, rgb('grey', 0))

    def xlr_combo(self, cx, cy):
        self.disc(cx, cy, 12, rgb('grey', 7))
        self.disc(cx, cy, 11, rgb('grey', 1))
        self.disc(cx, cy, 4, rgb('grey', 6))
        self.disc(cx, cy, 3, rgb('grey', 0))
        for dx, dy in ((-6, -4), (6, -4), (0, 7)):
            self.disc(cx + dx, cy + dy, 2, rgb('grey', 0))
        self.rect(cx - 2, cy - 12, 4, 2, rgb('grey', 9))

    def xlr_female(self, cx, cy):
        self.disc(cx, cy, 12, rgb('grey', 8))
        self.disc(cx, cy, 10, rgb('grey', 1))
        for dx, dy in ((-5, -3), (5, -3), (0, 5)):
            self.disc(cx + dx, cy + dy, 2, rgb('grey', 0))

    def usb_c(self, cx, cy):
        self.rect(cx - 5, cy - 2, 10, 4, rgb('grey', 8))
        self.rect(cx - 4, cy - 1, 8, 2, rgb('grey', 0))

    def usb_a(self, cx, cy, blue=True):
        self.rect(cx - 7, cy - 3, 14, 6, rgb('grey', 8))
        self.rect(cx - 6, cy - 2, 12, 4, rgb('grey', 0))
        self.rect(cx - 6, cy - 2, 12, 2, rgb('blue', 3) if blue else rgb('grey', 11))

    def usb_b(self, cx, cy):
        self.rect(cx - 6, cy - 6, 12, 11, rgb('grey', 8))
        self.rect(cx - 4, cy - 4, 8, 7, rgb('grey', 0))

    def rj45(self, cx, cy):
        self.rect(cx - 8, cy - 7, 16, 14, rgb('grey', 7))
        self.rect(cx - 6, cy - 5, 12, 9, rgb('grey', 0))
        self.rect(cx - 2, cy + 4, 4, 2, rgb('grey', 0))
        self.rect(cx - 7, cy - 7, 3, 2, rgb('green', 3))
        self.rect(cx + 4, cy - 7, 3, 2, rgb('amber', 3))

    def iec(self, cx, cy):
        self.rect(cx - 14, cy - 10, 28, 20, rgb('grey', 7))
        self.d.polygon([(cx - 11, cy - 7), (cx + 11, cy - 7), (cx + 11, cy + 3), (cx + 6, cy + 7), (cx - 6, cy + 7), (cx - 11, cy + 3)], fill=rgb('grey', 0))
        for dx in (-5, 0, 5):
            self.rect(cx + dx - 1, cy - 3 + (2 if dx == 0 else 0), 2, 5, rgb('grey', 9))

    def rocker(self, cx, cy):
        self.rect(cx - 7, cy - 10, 14, 20, rgb('grey', 6))
        self.rect(cx - 5, cy - 8, 10, 16, rgb('grey', 0))
        self.rect(cx - 5, cy - 8, 10, 7, rgb('grey', 2))

    def nema(self, cx, cy):
        self.disc(cx, cy, 17, rgb('grey', 4))
        self.disc(cx, cy, 15, rgb('grey', 2))
        self.rect(cx - 7, cy - 6, 3, 8, rgb('grey', 0))
        self.rect(cx + 4, cy - 6, 3, 9, rgb('grey', 0))
        self.disc(cx, cy + 9, 3, rgb('grey', 0))

    def vent(self, x, y, w, h, pitch=4):
        for i in range(0, w - 1, pitch):
            self.rect(x + i, y, 2, h, rgb('grey', 0))

    def save(self):
        self.im.save(os.path.join(FACES, self.name + '.png'))
        return 'panel:' + self.name


class Shape:
    def __init__(self, id, name, kind, size, palette, sources, note, maker, model, tags):
        self.j = {'v': 1, 'id': id, 'name': name, 'kind': kind, 'size': list(size), 'basis': 'spec',
                  'sources': sources + [{'what': 'layout', 'seen': SEEN, 'note': note}],
                  'maker': maker, 'model': model, 'tags': list(tags), 'palette': palette, 'parts': [], 'ports': []}
        self.w, self.d, self.h = size

    def part(self, id, shape, at, size, color, **kw):
        p = {'id': id, 'shape': shape, 'at': [round(v, 2) for v in at], 'size': [round(v, 2) for v in size], 'color': color}
        p.update(kw)
        self.j['parts'].append(p)

    def port(self, id, kind, at, label, on=None):
        q = {'id': id, 'kind': kind, 'at': [round(v, 2) for v in at], 'label': label}
        if on:
            q['on'] = on
        self.j['ports'].append(q)

    # Where a point painted on a face is, in the shape's own frame.
    def front_at(self, ix, iy, top):
        return (ix - self.w / 2, self.d / 2, top - iy)

    def back_at(self, ix, iy, top):
        return (self.w / 2 - ix, -self.d / 2, top - iy)

    def readout(self, face, key, x, y, w, h, unit=''):
        # A live reading drawn on the painted panel, in panel pixels (mm).
        self.j.setdefault('x-readouts', []).append({'face': face, 'key': key, 'at': [x, y, w, h], 'unit': unit})

    def save(self):
        if not self.j['ports']:
            del self.j['ports']
        with open(os.path.join(LIB, self.j['id'] + '.json'), 'w') as f:
            json.dump(self.j, f, indent=1, ensure_ascii=False)
            f.write('\n')


BLACK = rgb('grey', 1)


def speaker_front(name, w, h, cone, cone_shade, tweeter, logo, logo_at, port_slot):
    p = Panel(name, w, h, rgb('grey', 1))
    cx = w // 2
    # Tweeter in its waveguide, near the top.
    ty = 62
    p.disc(cx, ty, 36, rgb('grey', 0))
    p.disc(cx, ty, 33, rgb('grey', 2))
    p.disc(cx, ty, 16, rgb('grey', 0))
    p.disc(cx, ty, 13, tweeter)
    p.disc(cx - 4, ty - 4, 4, cone_shade)
    # Woofer: surround, cone, dust cap.
    wy = h - 110 if port_slot else h - 98
    p.disc(cx, wy, 70, rgb('grey', 0))
    p.disc(cx, wy, 66, rgb('grey', 2))
    p.disc(cx, wy, 58, cone)
    # Woven fibre: a fine cross-hatch one step off the cone colour.
    for i in range(-58, 58, 3):
        for j in range(-58, 58, 3):
            if i * i + j * j < 56 * 56 and (i + j) % 6 == 0:
                p.rect(cx + i, wy + j, 1, 1, cone_shade)
    p.disc(cx, wy, 20, cone_shade)
    p.disc(cx - 5, wy - 5, 8, cone)
    if port_slot:
        # Front-firing slot port across the bottom of the baffle.
        p.rect(14, h - 28, w - 28, 16, rgb('grey', 0))
        p.rect(14, h - 28, w - 28, 2, rgb('grey', 3))
    lx, ly = logo_at
    p.text(lx, ly, logo, rgb('grey', 12), 2)
    return p


def krk():
    w, d, h = 190, 241, 285
    s = Shape('krk-rokit-5-g4', 'KRK Rokit 5 G4', 'speaker', (w, d, h), {'case': 'grey.1', 'baffle': 'grey.1', 'plate': 'grey.2'},
              [{'url': 'https://www.recordingmag.com/resources/featured-reviews/krk-rokit-5-g4/', 'what': 'dimensions, yellow woven Kevlar woofer and tweeter, front slot port, rear LCD, encoder and combo input', 'seen': SEEN}],
              'Front and rear arrangement from the review and the product line; positions estimated, not yet checked against a photo.',
              'KRK', 'RP5 G4', ['speaker', 'studio monitor', 'krk', 'fine detail'])
    yellow, yellow_dark = rgb('amber', 3), rgb('amber', 2)
    front = speaker_front('krk-rokit-5-g4-front', w, h, yellow, yellow_dark, yellow, 'KRK', (w - 40, 112), True)
    rear = Panel('krk-rokit-5-g4-rear', w - 10, h - 10, rgb('grey', 2))
    rw = rear.w
    # LCD and its encoder at the top, the combo input below, power at the bottom.
    rear.rect(30, 30, 70, 36, rgb('grey', 0))
    rear.rect(33, 33, 64, 30, rgb('cyan', 1))
    rear.text(38, 40, 'EQ', rgb('cyan', 3))
    rear.text(38, 50, 'LOW', rgb('cyan', 3))
    rear.knob(132, 48, 14)
    rear.text(118, 70, 'MENU', rgb('grey', 10))
    rear.xlr_combo(rw // 2, 130)
    rear.text(rw // 2 - 14, 148, 'INPUT', rgb('grey', 10))
    rear.rocker(rw // 2 - 36, h - 60)
    rear.iec(rw // 2 + 22, h - 60)
    rear.text(rw // 2 - 50, h - 42, 'POWER', rgb('grey', 10))
    s.part('cabinet', 'rbox', (0, -2, 0), (w, d - 8, h), 'case', r=10)
    s.part('front-baffle', 'rbox', (0, d / 2 - 3, 0), (w, 6, h), 'baffle', r=3, faces={'front': front.save()})
    s.part('rear-plate', 'panel', (0, -d / 2 + 1, 5), (w - 10, 2, h - 10), 'plate', faces={'back': rear.save()})
    top = 5 + (h - 10)
    s.port('input', 'xlr3', s.back_at(5 + rw // 2, 130, top), 'Combo input (XLR / 1/4")', on='rear-plate')
    s.port('power-in', 'iec-c14', s.back_at(5 + rw // 2 + 22, h - 60, top), 'Power', on='rear-plate')
    s.save()


def hs5():
    w, d, h = 170, 222, 285
    s = Shape('yamaha-hs5', 'Yamaha HS5', 'speaker', (w, d, h), {'case': 'grey.1', 'baffle': 'grey.1', 'plate': 'grey.2'},
              [{'url': 'https://www.thomann.co.uk/yamaha_hs_5.htm', 'what': 'dimensions (170 W x 285 H x 222 D mm), rear XLR and TRS inputs, level, room control and high trim', 'seen': SEEN}],
              'White woofer cone on a black cabinet, rear bass port; positions estimated, not yet checked against a photo.',
              'Yamaha', 'HS5', ['speaker', 'studio monitor', 'yamaha', 'fine detail'])
    white, white_dark = rgb('grey', 12), rgb('grey', 10)
    front = speaker_front('yamaha-hs5-front', w, h, white, white_dark, rgb('grey', 2), 'YAMAHA', (12, h - 22), False)
    # Power light, top right.
    front.disc(w - 18, 18, 3, rgb('grey', 12))
    front.save()
    rear = Panel('yamaha-hs5-rear', w - 10, h - 10, rgb('grey', 2))
    rw = rear.w
    rear.disc(rw // 2, 52, 26, rgb('grey', 0))  # bass port
    rear.ring(rw // 2, 52, 26, 3, rgb('grey', 4))
    rear.knob(36, 108, 11)
    rear.text(22, 124, 'LEVEL', rgb('grey', 10))
    for i, (label, y) in enumerate((('ROOM', 100), ('TRIM', 128))):
        rear.rect(78, y, 26, 10, rgb('grey', 0))
        rear.rect(80 + i * 10, y + 2, 8, 6, rgb('grey', 9))
        rear.text(108, y + 3, label, rgb('grey', 10))
    rear.xlr_female(46, 170)
    rear.jack635(110, 170)
    rear.text(36, 186, 'XLR', rgb('grey', 10))
    rear.text(100, 186, 'TRS', rgb('grey', 10))
    rear.rocker(48, h - 52)
    rear.iec(110, h - 52)
    s.part('cabinet', 'rbox', (0, -2, 0), (w, d - 8, h), 'case', r=4)
    s.part('front-baffle', 'rbox', (0, d / 2 - 3, 0), (w, 6, h), 'baffle', r=3, faces={'front': 'panel:yamaha-hs5-front'})
    s.part('rear-plate', 'panel', (0, -d / 2 + 1, 5), (w - 10, 2, h - 10), 'plate', faces={'back': rear.save()})
    top = 5 + (h - 10)
    s.port('input-xlr', 'xlr3', s.back_at(5 + 46, 170, top), 'XLR input', on='rear-plate')
    s.port('input-trs', 'trs-635', s.back_at(5 + 110, 170, top), 'TRS input', on='rear-plate')
    s.port('power-in', 'iec-c14', s.back_at(5 + 110, h - 52, top), 'Power', on='rear-plate')
    s.save()


def scarlett():
    w, d, h = 180, 117, 47.5
    s = Shape('focusrite-scarlett-2i2-g4', 'Focusrite Scarlett 2i2 (4th gen)', 'audio-interface', (w, d, h),
              {'case': 'red.0', 'panel': 'grey.1'},
              [{'url': 'https://userguides.focusrite.com/hc/en-gb/articles/19640363197458-2i2-4th-Gen-hardware-features', 'what': 'front and back controls and connectors, in order', 'seen': SEEN},
               {'url': 'https://focusrite.com/products/scarlett-2i2', 'what': 'dimensions', 'seen': '2026-12-01'}],
              'Scarlett red anodised case with black front and back panels; controls in the user guide\'s order, positions estimated, not yet checked against a photo.',
              'Focusrite', 'Scarlett 2i2 4th Gen', ['audio interface', 'focusrite', 'fine detail'])
    fh = int(h) - 6
    front = Panel('focusrite-scarlett-2i2-g4-front', w - 4, fh, rgb('grey', 1))
    halo = rgb('green', 3)
    for i, x in enumerate((20, 62)):
        front.ring(x, 18, 15, 2, halo)
        front.knob(x, 18, 11)
        front.text(x - 2, 34, str(i + 1), rgb('grey', 10))
        front.jack635(x + 22, 26)
    # The six small buttons: select, 48V, inst, auto, safe, air.
    for i in range(6):
        bx, by = 104 + (i % 3) * 9, 10 + (i // 3) * 11
        front.rect(bx, by, 6, 5, rgb('grey', 3))
        front.rect(bx + 1, by - 2, 4, 1, rgb('grey', 11) if i else rgb('green', 3))
    front.knob(146, 17, 12, cap=rgb('grey', 4))
    front.text(136, 34, 'OUT', rgb('grey', 10))
    front.rect(160, 8, 3, 2, rgb('green', 3))  # USB light
    front.knob(166, 28, 6)
    front.jack635(166, 12)
    back = Panel('focusrite-scarlett-2i2-g4-back', w - 4, fh, rgb('grey', 1))
    back.rect(8, 16, 5, 7, rgb('grey', 0))  # Kensington slot
    back.usb_c(24, 20)
    back.text(18, 28, '5V', rgb('grey', 10))
    back.usb_c(42, 20)
    back.text(36, 28, 'USB', rgb('grey', 10))
    for x, label in ((64, 'R'), (84, 'L')):
        back.jack635(x, 18)
        back.text(x - 1, 30, label, rgb('grey', 10))
    for x, label in ((120, '2'), (152, '1')):
        back.xlr_combo(x, 19)
        back.text(x - 1, 33, label, rgb('grey', 10))
    s.part('case', 'rbox', (0, 0, 0), (w, d, h), 'case', r=6)
    s.part('front-panel', 'panel', (0, d / 2 + .7, 3), (w - 4, 1.5, fh), 'panel', faces={'front': front.save()})
    s.part('back-panel', 'panel', (0, -d / 2 - .7, 3), (w - 4, 1.5, fh), 'panel', faces={'back': back.save()})
    top = 3 + fh
    s.j['size'][1] = d + 3
    s.d = d
    s.port('usb', 'usb-c', s.back_at(2 + 42, 20, top), 'USB', on='back-panel')
    s.port('out-r', 'trs-635', s.back_at(2 + 64, 18, top), 'Output R', on='back-panel')
    s.port('out-l', 'trs-635', s.back_at(2 + 84, 18, top), 'Output L', on='back-panel')
    s.port('in-2', 'xlr3', s.back_at(2 + 120, 19, top), 'Input 2', on='back-panel')
    s.port('in-1', 'xlr3', s.back_at(2 + 152, 19, top), 'Input 1', on='back-panel')
    s.port('headphones', 'trs-635', s.front_at(2 + 166, 12, top), 'Headphones', on='front-panel')
    s.save()


def din(p, cx, cy):
    p.disc(cx, cy, 8, rgb('grey', 7))
    p.disc(cx, cy, 7, rgb('grey', 0))
    for dx, dy in ((-4, 0), (4, 0), (0, -4), (-3, -3), (3, -3)):
        p.rect(cx + dx, cy + dy, 1, 1, rgb('grey', 9))


def rca(p, cx, cy, ring):
    p.disc(cx, cy, 5, ring)
    p.disc(cx, cy, 3, rgb('grey', 9))
    p.disc(cx, cy, 1, rgb('grey', 0))


def lcd(p, x, y, w, h, bars=False):
    p.rect(x - 1, y - 1, w + 2, h + 2, rgb('grey', 0))
    p.rect(x, y, w, h, rgb('blue', 0))
    if bars:
        for i in range(0, w - 6, 5):
            lvl = (i * 7) % (h - 6) + 3
            p.rect(x + 3 + i, y + h - 3 - lvl, 3, lvl, rgb('green', 3) if lvl < h * .6 else rgb('amber', 3))


def motu_m2():
    w, d, h = 191, 108, 45
    s = Shape('motu-m2', 'MOTU M2', 'audio-interface', (w, d, h), {'case': 'grey.2', 'panel': 'grey.1'},
              [{'url': 'https://www.soundonsound.com/reviews/motu-m4-m2', 'what': 'front and rear controls and connectors (metal case, colour LCD meters, rear MIDI, TRS and RCA outputs, power switch)', 'seen': SEEN},
               {'url': 'https://www.thomann.co.uk/motu_m2.htm', 'what': 'dimensions', 'seen': '2026-12-01'}],
              'Positions estimated from the review\'s list, not yet checked against a photo.', 'MOTU', 'M2', ['audio interface', 'motu', 'fine detail'])
    fh = h - 6
    f = Panel('motu-m2-front', w - 4, fh, rgb('grey', 1))
    for i, x in enumerate((16, 44)):
        f.xlr_combo(x, 15)
        f.knob(x, 32, 5)
    for i, x in enumerate((64, 74)):
        f.rect(x, 8, 6, 4, rgb('grey', 3))
        f.rect(x + 1, 6, 4, 1, rgb('red', 2))
        f.rect(x, 20, 6, 4, rgb('grey', 3))
        f.rect(x + 1, 18, 4, 1, rgb('green', 3))
    lcd(f, 88, 7, 40, 25)
    f.knob(146, 19, 12, cap=rgb('grey', 4))
    f.text(138, 34, 'MON', rgb('grey', 10))
    f.knob(172, 12, 6)
    f.jack635(172, 30)
    b = Panel('motu-m2-back', w - 4, fh, rgb('grey', 1))
    b.rocker(14, 19)
    b.usb_c(36, 19)
    din(b, 56, 19)
    din(b, 76, 19)
    b.text(48, 30, 'MIDI', rgb('grey', 10))
    rca(b, 100, 12, rgb('red', 2))
    rca(b, 100, 26, rgb('grey', 11))
    for x, label in ((130, 'R'), (160, 'L')):
        b.jack635(x, 18)
        b.text(x - 1, 30, label, rgb('grey', 10))
    s.part('case', 'rbox', (0, 0, 0), (w, d, h), 'case', r=4)
    s.part('front-panel', 'panel', (0, d / 2 + .7, 3), (w - 4, 1.5, fh), 'panel', faces={'front': f.save()})
    s.part('back-panel', 'panel', (0, -d / 2 - .7, 3), (w - 4, 1.5, fh), 'panel', faces={'back': b.save()})
    s.j['size'][1] = d + 3
    top = 3 + fh
    s.port('usb', 'usb-c', s.back_at(2 + 36, 19, top), 'USB-C', on='back-panel')
    s.port('out-r', 'trs-635', s.back_at(2 + 130, 18, top), 'Output R', on='back-panel')
    s.port('out-l', 'trs-635', s.back_at(2 + 160, 18, top), 'Output L', on='back-panel')
    s.port('in-1', 'xlr3', s.front_at(2 + 16, 15, top), 'Input 1', on='front-panel')
    s.port('in-2', 'xlr3', s.front_at(2 + 44, 15, top), 'Input 2', on='front-panel')
    s.port('headphones', 'trs-635', s.front_at(2 + 172, 30, top), 'Headphones', on='front-panel')
    s.save()


def rack_ears(p, w, h, ear):
    for x in (0, w - ear):
        p.rect(x, 0, ear, h, rgb('grey', 2))
        for y in (h // 2 - 8, h // 2 + 8) if h > 60 else (h // 2,):
            p.d.rounded_rectangle([x + ear // 2 - 5, y - 3, x + ear // 2 + 5, y + 3], radius=3, fill=rgb('grey', 0))


def motu_828():
    """MOTU 828 (2024), from MOTU's 828 User Guide: the front panel (page
    11) and rear panel (page 12) photos, measured at about 1 px per mm,
    and the rack note on page 9 (1U, 12.25 in deep, four 10-32 rack
    screws). A one-piece black faceplate whose ends are the rack ears (the
    "828" and MOTU marks sit on them between the two screw slots), a
    folded steel sleeve behind it with an inset rear panel."""
    from meshes import Mesh
    W, DEPTH, H = 482.6, 311.0, 44.0
    plate = 4.0
    body_w, body_h = 440.0, 43.3                 # rear photo, scaled to the 1U height
    knob_out = 18.0                              # the big knob's reach in front of the plate
    front = DEPTH / 2                            # front of the big knob
    face = front - knob_out                      # faceplate front
    ears = face - plate                          # mounting plane
    chassis_d = DEPTH - knob_out - plate
    guide = 'https://cdn-data.motu.com/manuals/usb-c-audio/828_User_Guide.pdf'
    s = Shape('motu-828-2024', 'MOTU 828 (2024)', 'audio-interface', (W, DEPTH, H), {'case': 'grey.1', 'panel': 'grey.1', 'knob': 'grey.8', 'big': 'grey.9', 'power': 'grey.0', 'button': 'grey.3'},
              [{'url': guide, 'what': 'front panel photo and call-outs (page 11), rear panel photo and call-outs (page 12), rack mounting: 1U, 12.25 in (311 mm) deep, four 10-32 or M6 rack screws (page 9)', 'seen': '2026-12-05'}],
              'Positions measured from the user guide photos (about 1 mm per pixel). Chassis width and the knob heights are estimated.', 'MOTU', '828 (2024)', ['audio interface', 'motu', 'rack', 'fine detail'])
    s.j['sources'][-1]['seen'] = '2026-12-05'
    f = Panel('motu-828-2024-front', W, H, rgb('grey', 1))
    # Ears: the plate's ends, a screw slot top and bottom on the rail holes.
    hx = (W - 465.1) / 2
    for x in (hx, W - hx):
        for y in (H - 38.1, H - 6.35):
            f.d.rounded_rectangle([x - 4, y - 2.5, x + 4, y + 2.5], radius=2, fill=rgb('grey', 0))
    f.text(4, 19, '828', rgb('grey', 11), 2)
    # The MOTU wordmark: wide bold capitals, about 24 x 6 mm on the plate.
    wm = {'M': ['10001', '11011', '10101', '10001', '10001'], 'O': ['01110', '10001', '10001', '10001', '01110'],
          'T': ['11111', '00100', '00100', '00100', '00100'], 'U': ['10001', '10001', '10001', '10001', '01110']}
    x0 = round(W - 27.6)   # 455 mm: the guide's photo puts it over the right ear
    for ch in 'MOTU':
        for j, row in enumerate(wm[ch]):
            for i, bit in enumerate(row):
                if bit == '1':
                    f.rect(x0 + i, 19 + j, 1, 1, rgb('grey', 11))
        x0 += 6
    f.text(32, 3, 'MIC/LINE/INST', rgb('grey', 7))
    for x in (35.9, 67.2):
        f.xlr_combo(int(x), 22)
        f.disc(int(x) + 12, 32, 2, rgb('grey', 9))        # lock tab
    for i, x in enumerate((91.8, 114.0)):
        f.jack635(int(x), 31)
        f.text(int(x) - 1, 20, str(i + 1), rgb('grey', 8))
    f.text(152, 4, 'GAIN', rgb('grey', 8))
    for x, c in ((139.7, rgb('cyan', 4)), (152.2, rgb('red', 3)), (170.6, rgb('cyan', 4)), (182.6, rgb('red', 3))):
        f.disc(int(x), 33, 2, c)
    for (x, y, label) in ((203.6, 10.5, 'A/B'), (203.6, 22.3, 'A'), (203.6, 33.7, 'B'), (218.3, 10.5, 'MUTE'), (218.3, 22.3, 'MONO'), (218.3, 33.7, 'TALK')):
        f.rect(int(x) - 6, int(y) - 4, 12, 8, rgb('grey', 0))     # the button's guide hole
    # The display bay: a darker inset with the colour screen (blank: the room
    # draws live levels on it, never made-up ones).
    f.rect(233, 1, 124, H - 2, rgb('grey', 0))
    f.rect(244, 6, 102, 34, rgb('grey', 0))
    f.rect(245, 7, 100, 32, rgb('blue', 0))
    f.text(368, 3, 'MENU', rgb('grey', 8))
    f.rect(232, 0, 1, H, rgb('grey', 3))                         # seams of the display bay
    f.rect(357, 0, 1, H, rgb('grey', 3))
    for x in (369.2, 383.9):
        f.rect(int(x) - 6, 30, 12, 8, rgb('grey', 0))
    s.readout('front', 'audio.meters', 245, 7, 100, 32)
    b = Panel('motu-828-2024-back', body_w - 3, body_h - 3, rgb('grey', 1))
    bx = lambda x: x - 1.5     # rear photo is measured on the whole sleeve
    b.iec(int(bx(17.2)), 19)
    for y in (13, 29.6):
        b.disc(int(bx(48.4)), int(y), 6, rgb('grey', 8))          # word clock BNC
        b.disc(int(bx(48.4)), int(y), 3, rgb('grey', 0))
    b.text(int(bx(62)), 9, 'MOTU', rgb('grey', 9))
    b.text(int(bx(62)), 16, '828', rgb('grey', 11), 2)
    for x in (89.8, 100.4, 114.0, 124.6):
        b.rect(int(bx(x)) - 4, 8, 9, 8, rgb('grey', 0))            # optical
    b.usb_c(int(bx(114.4)), 32)
    for y in (16.1, 29.6):
        rca(b, int(bx(148.7)), int(y), rgb('amber', 3))
    din(b, int(bx(166.3)), 24)
    din(b, int(bx(188.1)), 24)
    b.jack635(int(bx(204.7)), 30)
    lo = (220.7, 237.9, 254.6, 270.6)
    li = (337.7, 354.3, 371.0, 387.0)
    for xs in (lo, li):
        for x in xs:
            b.jack635(int(bx(x)), 13)
            b.jack635(int(bx(x)), 30)
    for x in (290.9, 316.6):
        b.xlr_female(int(bx(x)), 23)
    for x in (404.2, 419.3):
        b.jack635(int(bx(x)), 13)
        b.jack635(int(bx(x)), 30)
    # Sleeve: a folded steel U over the top and sides (continuous bends),
    # open at the back, with the rear panel set 2 mm inside it.
    s.part('sleeve', 'box', (0, ears - chassis_d / 2, 0.35), (body_w, chassis_d, body_h), 'case', open='back', wall=1.2)
    s.part('rear-panel', 'panel', (0, ears - chassis_d + 2.75, 1.85), (body_w - 3, 1.5, body_h - 3), 'panel', faces={'back': b.save()})
    s.part('faceplate', 'panel', (0, ears + plate / 2, 0), (W, plate, H), 'panel', faces={'front': f.save()})
    # Controls that stand off the plate: knobs, the big monitor knob, the
    # power button and the push buttons, each in its own mesh.
    def fz(y):            # panel y (from the top) to height
        return H - y
    knobs = Mesh()
    for x, y, r, out in ((91.8, 10.5, 6.8, 13), (114.0, 10.5, 6.8, 13), (144.3, 10.5, 6.8, 13), (174.9, 10.5, 6.8, 13), (377.9, 10.5, 6.2, 12)):
        knobs.prism_y(x - W / 2, fz(y), r, face, face + out, 16, r - .8)
    big = Mesh()
    big.prism_y(414.5 - W / 2, fz(22.3), 15.5, face, face + knob_out, 20, 14.5)
    power = Mesh()
    power.prism_y(442.9 - W / 2, fz(22.3), 8.5, face, face + 3, 16, 8.2)
    buttons = Mesh()
    for (x, y) in ((203.6, 10.5), (203.6, 22.3), (203.6, 33.7), (218.3, 10.5), (218.3, 22.3), (218.3, 33.7), (369.2, 34), (383.9, 34)):
        buttons.box(x - W / 2 - 4.7, face, fz(y) - 2.8, x - W / 2 + 4.7, face + 2.2, fz(y) + 2.8)
    meshes = []
    for pid, m, colour in (('knobs', knobs, 'knob'), ('monitor-knob', big, 'big'), ('power-button', power, 'power'), ('buttons', buttons, 'button')):
        at, size, mesh = m.attach(pid)
        s.part(pid, 'box', at, size, colour)
        meshes.append(mesh)
    s.j['x-pixel-meshes'] = meshes
    s.j['snaps'] = [{'id': 'rack-ears', 'kind': 'rack', 'at': [0, round(ears, 2), 0]}]
    s.j['x-rack'] = {'screws': [[x, z] for x in (-465.1 / 2, 465.1 / 2) for z in (6.35, 38.1)]}
    # Sockets, on their painted holes.
    def rear(x, y):
        return (W / 2 - (W - body_w) / 2 - x, ears - chassis_d + 2, fz(y) + .35)
    def fr(x, y):
        return (x - W / 2, face, fz(y))
    s.port('usb', 'usb-c', rear(114.4, 32), 'USB-C', on='rear-panel')
    s.port('power-in', 'iec-c14', rear(17.2, 19), 'Power', on='rear-panel')
    s.port('main-l', 'xlr3', rear(316.6, 23), 'Main out L', on='rear-panel')
    s.port('main-r', 'xlr3', rear(290.9, 23), 'Main out R', on='rear-panel')
    for i in range(4):
        for row, y in ((0, 13), (1, 30)):
            n = i + 1 + row * 4
            s.port(f'line-out-{n}', 'trs-635', rear(lo[i], y), f'Line out {n}', on='rear-panel')
            s.port(f'line-in-{n}', 'trs-635', rear(li[i], y), f'Line in {n}', on='rear-panel')
    s.port('in-1', 'xlr3', fr(35.9, 22), 'Input 1', on='faceplate')
    s.port('in-2', 'xlr3', fr(67.2, 22), 'Input 2', on='faceplate')
    s.port('phones-1', 'trs-635', fr(91.8, 31), 'Headphones 1', on='faceplate')
    s.port('phones-2', 'trs-635', fr(114.0, 31), 'Headphones 2', on='faceplate')
    s.save()


def cyberpower():
    # 17.3 in (439.4 mm) is the chassis; the front-mounted ears bring it
    # to 19 in. Ear screw holes estimated at the outer rail holes.
    w, d, h = 482.6, 236.2, 45.7
    body = 439.4
    s = Shape('cyberpower-or500lcdrm1u', 'CyberPower OR500LCDRM1U', 'ups', (w, d, h), {'case': 'grey.1', 'panel': 'grey.1'},
              [{'url': 'https://www.manualsdir.com/manuals/60029/cyberpower-systems-649532715015-or500lcdrm1u.html', 'what': 'metal 1U case, blue LCD, 6 outlets (4 battery + surge, 2 surge only), USB, DB9 serial, RJ11/RJ45 in and out, resettable breaker, 10 ft NEMA 5-15P cord', 'seen': SEEN},
               {'url': 'https://www.bhphotovideo.com/c/product/981763-REG/cyberpower_or500lcdrm1u_500va_ups_smart_app.html', 'what': 'dimensions', 'seen': '2026-12-01'}],
              'Positions estimated from the published lists, not yet checked against a photo.', 'CyberPower', 'OR500LCDRM1U', ['ups', 'cyberpower', 'rack', 'fine detail'])
    f = Panel('cyberpower-or500lcdrm1u-front', w, h, rgb('grey', 1))
    # Ears: 21.6 mm each side, a screw slot over the outer rail holes
    # (6.35 and 38.1 mm up); the chassis face is between them.
    ox = round((w - body) / 2)
    for x in (0, f.w - ox):
        f.rect(x, 0, ox, h, rgb('grey', 2))
        for z in (6.35, 38.1):
            y, cx = round(h - z), x + ox / 2 + (1.0 if x else -1.0)
            f.d.rounded_rectangle([cx - 5, y - 3, cx + 5, y + 3], radius=3, fill=rgb('grey', 0))
    f.vent(ox + 40, 8, 140, 30, 5)
    f.rect(ox + 200, 9, 62, 26, rgb('grey', 0))
    f.rect(ox + 202, 11, 58, 22, rgb('blue', 3))
    # The LCD is left blank: the room writes the live charge on it
    # (x-readouts), never a made-up number.
    s.readout('front', 'ups.charge', ox + 202, 11, 58, 22, '%')
    f.disc(ox + 290, 22, 7, rgb('grey', 3))
    f.disc(ox + 290, 22, 3, rgb('green', 3))
    f.rect(ox + 310, 18, 12, 8, rgb('grey', 3))
    f.vent(ox + 340, 8, 70, 30, 5)
    f.text(ox + 46, 2, 'CYBERPOWER', rgb('grey', 9))
    b = Panel('cyberpower-or500lcdrm1u-back', body, h, rgb('grey', 2))
    for i in range(6):
        b.nema(30 + i * 40, 23)
    b.text(18, 2, 'BATTERY', rgb('grey', 10))
    b.text(178, 2, 'SURGE', rgb('grey', 10))
    b.usb_b(272, 23)
    b.rect(292, 16, 26, 14, rgb('grey', 7))   # DB9
    b.rect(294, 18, 22, 10, rgb('grey', 0))
    b.rj45(334, 23)
    b.rj45(354, 23)
    b.disc(380, 23, 7, rgb('grey', 0))      # breaker
    b.disc(380, 23, 4, rgb('grey', 9))
    b.disc(408, 23, 9, rgb('grey', 0))      # cord strain relief
    s.part('chassis', 'box', (0, -3, 0), (body, d - 6, h), 'case')
    s.part('front-panel', 'panel', (0, d / 2 - 1.5, 0), (w, 3, h), 'panel', faces={'front': f.save()})
    s.part('back-panel', 'panel', (0, -d / 2 + .75, 0), (body, 1.5, h), 'panel', faces={'back': b.save()})
    ox = (w - body) / 2
    for i in range(6):
        s.port(f'outlet-{i + 1}', 'nema-5-15', s.back_at(ox + 30 + i * 40, 23, h), ('Battery + surge ' if i < 4 else 'Surge only ') + str(i + 1), on='back-panel')
    s.port('usb', 'usb-b', s.back_at(ox + 272, 23, h), 'USB (HID)', on='back-panel')
    s.port('net-in', 'rj45', s.back_at(ox + 334, 23, h), 'RJ45 in', on='back-panel')
    s.port('net-out', 'rj45', s.back_at(ox + 354, 23, h), 'RJ45 out', on='back-panel')
    s.j['snaps'] = [{'id': 'rack-ears', 'kind': 'rack', 'at': [0, round(d / 2 - 3, 2), 0]}]
    s.j['x-rack'] = {'screws': [[x, z] for x in (-465.1 / 2, 465.1 / 2) for z in (6.35, 38.1)]}
    s.save()


def apc():
    w, d, h = 100, 368, 260
    s = Shape('apc-br1500ms2', 'APC Back-UPS Pro BR1500MS2', 'ups', (w, d, h), {'case': 'grey.1', 'panel': 'grey.1'},
              [{'url': 'https://www.mouser.com/datasheet/2/357/1/BR1500MS2_document-3053125.pdf', 'what': 'dimensions (H 26 x W 10 x D 36.8 cm), black, front LCD, USB-A and USB-C charging, 10 NEMA 5-15R (6 battery, 4 surge), RJ45 and coax protection', 'seen': SEEN}],
              'Positions estimated from the datasheet\'s lists, not yet checked against a photo.', 'APC', 'BR1500MS2', ['ups', 'apc', 'fine detail'])
    f = Panel('apc-br1500ms2-front', w, h, rgb('grey', 1))
    f.rect(18, 26, 64, 40, rgb('grey', 0))
    f.rect(20, 28, 60, 36, rgb('blue', 3))
    s.readout('front', 'ups.charge', 20, 28, 60, 36, '%')
    f.disc(50, 86, 8, rgb('grey', 3))
    f.disc(50, 86, 3, rgb('green', 3))
    f.usb_a(36, 112, blue=False)
    f.usb_c(64, 112)
    f.vent(14, 150, 72, 90, 6)
    f.text(36, 8, 'APC', rgb('grey', 11), 2)
    b = Panel('apc-br1500ms2-back', w, h, rgb('grey', 2))
    outlets = []
    for i in range(10):
        col, row = i % 2, i // 2
        cx, cy = 28 + col * 44, 30 + row * 40
        b.nema(cx, cy)
        outlets.append((cx, cy))
    b.rj45(28, 228)
    b.rj45(56, 228)
    b.disc(80, 228, 6, rgb('grey', 8))  # coax
    b.disc(80, 228, 2, rgb('grey', 0))
    b.usb_b(28, 250)
    b.disc(72, 250, 8, rgb('grey', 0))   # cord
    s.part('case', 'rbox', (0, 0, 0), (w, d - 4, h), 'case', r=6)
    s.part('front-panel', 'panel', (0, d / 2 - 1, 0), (w, 2, h), 'panel', faces={'front': f.save()})
    s.part('back-panel', 'panel', (0, -d / 2 + 1, 0), (w, 2, h), 'panel', faces={'back': b.save()})
    for i, (cx, cy) in enumerate(outlets):
        s.port(f'outlet-{i + 1}', 'nema-5-15', s.back_at(cx, cy, h), ('Battery + surge ' if i < 6 else 'Surge only ') + str(i + 1), on='back-panel')
    s.port('usb', 'usb-b', s.back_at(28, 250, h), 'USB (data)', on='back-panel')
    s.save()


def m70q():
    w, d, h = 179, 182.9, 36.5
    s = Shape('lenovo-m70q-gen4', 'Lenovo ThinkCentre M70q Gen 4', 'mini-pc', (w, d, h), {'case': 'grey.1', 'panel': 'grey.1'},
              [{'url': 'https://psref.lenovo.com/syspool/Sys/PDF/ThinkCentre/ThinkCentre_M70q_Gen_4/ThinkCentre_M70q_Gen_4_Spec.html', 'what': 'dimensions, Raven black, front: USB-C, 2 USB-A, audio combo; rear: Ethernet, 2 USB 3.2 Gen 2, USB 2.0, HDMI 2.1, USB 3.2 Gen 1, DisplayPort 1.4, power', 'seen': SEEN}],
              'Port order from Lenovo\'s numbered overview; positions estimated, not yet checked against a photo.', 'Lenovo', 'ThinkCentre M70q Gen 4', ['mini pc', 'lenovo', 'fine detail'])
    fh = h - 4
    f = Panel('lenovo-m70q-gen4-front', w - 2, fh, rgb('grey', 1))
    f.disc(14, fh // 2, 5, rgb('grey', 3))
    f.disc(14, fh // 2, 2, rgb('grey', 11))
    f.usb_c(34, fh // 2)
    f.usb_a(54, fh // 2)
    f.usb_a(74, fh // 2)
    f.disc(92, fh // 2, 3, rgb('grey', 0))
    f.vent(104, 6, 64, fh - 12, 4)
    b = Panel('lenovo-m70q-gen4-back', w - 2, fh, rgb('grey', 1))
    b.disc(14, fh // 2, 5, rgb('grey', 7))   # power
    b.disc(14, fh // 2, 2, rgb('grey', 0))
    b.rect(30, 8, 22, 9, rgb('grey', 0))     # punch-out
    b.rect(38, 16, 14, 7, rgb('grey', 7))    # DisplayPort
    b.rect(40, 18, 10, 3, rgb('grey', 0))
    b.usb_a(62, 12)
    b.rect(56, 20, 15, 7, rgb('grey', 7))    # HDMI
    b.rect(58, 22, 11, 3, rgb('grey', 0))
    b.usb_a(82, 12, blue=False)
    b.usb_a(82, 23)
    b.usb_a(100, 23)
    b.rj45(120, fh // 2)
    b.vent(136, 6, 36, fh - 12, 4)
    s.part('case', 'rbox', (0, 0, 0), (w, d - 3, h), 'case', r=3)
    s.part('front-panel', 'panel', (0, d / 2 - 1.5, 2), (w - 2, 1.5, fh), 'panel', faces={'front': f.save()})
    s.part('back-panel', 'panel', (0, -d / 2 + 1.5, 2), (w - 2, 1.5, fh), 'panel', faces={'back': b.save()})
    top = 2 + fh
    s.port('power-in', 'dc-5521', s.back_at(1 + 14, fh // 2, top), 'Power', on='back-panel')
    s.port('displayport', 'displayport', s.back_at(1 + 45, 19, top), 'DisplayPort', on='back-panel')
    s.port('hdmi', 'hdmi-a', s.back_at(1 + 63, 23, top), 'HDMI', on='back-panel')
    s.port('usb-1', 'usb-a', s.back_at(1 + 62, 12, top), 'USB', on='back-panel')
    s.port('usb-2', 'usb-a', s.back_at(1 + 82, 12, top), 'USB 2.0', on='back-panel')
    s.port('usb-3', 'usb-a', s.back_at(1 + 82, 23, top), 'USB', on='back-panel')
    s.port('usb-4', 'usb-a', s.back_at(1 + 100, 23, top), 'USB', on='back-panel')
    s.port('lan', 'rj45', s.back_at(1 + 120, fh // 2, top), 'Ethernet', on='back-panel')
    s.save()


def tower_rear():
    """The generic tower template's back (core shape.dart), painted so its
    sockets show where its ports are."""
    w, h = 210, 460
    b = Panel('tower-rear', w, h, rgb('grey', 3))
    def at(x, z):  # a port at (x, z) in the template's frame -> image px
        return int(w / 2 - x), int(h - z)
    # I/O shield.
    b.rect(int(w / 2 - 90), h - 430, 50, 170, rgb('grey', 6))
    for x, z in ((55, 400), (55, 385), (75, 400), (75, 385)):
        b.usb_a(*at(x, z))
    b.usb_c(*at(65, 368))
    b.rj45(*at(65, 348))
    b.disc(*at(65, 322), 4, rgb('green', 2))
    # Graphics card bracket and its two outputs.
    b.rect(int(w / 2 - 60), h - 290, 110, 60, rgb('grey', 6))
    for x in (20, 45):
        cx, cy = at(x, 255)
        b.rect(cx - 8, cy - 4, 16, 8, rgb('grey', 8))
        b.rect(cx - 6, cy - 2, 12, 4, rgb('grey', 0))
    # Expansion slot covers.
    for i in range(4):
        b.rect(int(w / 2 - 60), h - 220 + i * 18, 110, 12, rgb('grey', 5))
    # Exhaust fan.
    b.disc(150, 120, 40, rgb('grey', 1))
    for r in range(8, 40, 6):
        b.ring(150, 120, r, 1, rgb('grey', 5))
    # Power supply at the bottom: inlet and fan.
    b.rect(10, h - 110, 190, 100, rgb('grey', 1))
    b.iec(*at(40, 60))
    b.rocker(at(40, 60)[0] + 26, at(40, 60)[1])
    for r in range(8, 38, 6):
        b.ring(145, h - 60, r, 1, rgb('grey', 5))
    b.save()


if __name__ == '__main__':
    krk()
    hs5()
    scarlett()
    motu_m2()
    motu_828()
    cyberpower()
    apc()
    m70q()
    tower_rear()
