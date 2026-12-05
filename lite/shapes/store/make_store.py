#!/usr/bin/env python3
"""Generic music store stock and fixtures, as shape files.

Writes lite/shapes/library/store-*.json (bundle them with
`cd lite/core && UPDATE_SHAPES=1 dart test test/shape_test.dart`) and the
painted faces they use into lite/app/assets/shape_faces/store-*.png.

Everything here is generic (no maker, no logo): typical sizes of the kind
of thing, so every shape is `basis: estimated` with a note saying so.
Real geometry, not painted fronts: knobs, handles, screws, jacks, casters,
slats, glass and shelves are solids, so they have depth and cast their own
edges in the room view. Paint is used only for wood grain, a sunburst and
grille cloth, the way the bass uses it.

Run: python3 lite/shapes/store/make_store.py
"""
import json
import math
import os
import random

from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.path.join(HERE, '..', 'library')
FACES = os.path.join(HERE, '..', '..', 'app', 'assets', 'shape_faces')
PALETTE = json.load(open(os.path.join(HERE, '..', '..', 'style', 'palette.json')))['ramps']
SEEN = '2026-12-04'


def rgb(ramp, step):
    h = PALETTE[ramp][max(0, min(step, len(PALETTE[ramp]) - 1))]
    return tuple(int(h[i:i + 2], 16) for i in (1, 3, 5))


# ---------------------------------------------------------------- meshes

class Mesh:
    """Disjoint closed solids merged into one x-pixel-mesh, in the part's
    own millimetres (x across, y back to front, z up from its bottom)."""

    def __init__(self, part, w, d, h):
        self.part, self.w, self.d, self.h = part, w, d, h
        self.v, self.t = [], []

    def _add(self, pts, tris):
        base = len(self.v)
        self.v.extend(pts)
        self.t.extend([(a + base, b + base, c + base) for a, b, c in tris])

    def cylinder(self, c0, c1, r, sides=12):
        """A closed cylinder from centre c0 to centre c1, radius r."""
        ax = [c1[i] - c0[i] for i in range(3)]
        L = math.sqrt(sum(a * a for a in ax))
        ax = [a / L for a in ax]
        tmp = [0, 0, 1] if abs(ax[2]) < .9 else [1, 0, 0]
        u = cross(ax, tmp)
        n = math.sqrt(sum(a * a for a in u))
        u = [a / n for a in u]
        w = cross(ax, u)
        ring = lambda c: [tuple(c[i] + r * (math.cos(2 * math.pi * k / sides) * u[i] + math.sin(2 * math.pi * k / sides) * w[i]) for i in range(3)) for k in range(sides)]
        pts = ring(c0) + ring(c1) + [tuple(c0), tuple(c1)]
        tris = []
        for k in range(sides):
            k2 = (k + 1) % sides
            tris += [(k, k2, sides + k2), (k, sides + k2, sides + k)]
            tris += [(2 * sides, k2, k)]
            tris += [(2 * sides + 1, sides + k, sides + k2)]
        self._add(pts, tris)

    def box(self, lo, hi):
        x0, y0, z0 = lo
        x1, y1, z1 = hi
        pts = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
        tris = [(0, 2, 1), (0, 3, 2), (4, 5, 6), (4, 6, 7), (0, 1, 5), (0, 5, 4), (1, 2, 6), (1, 6, 5), (2, 3, 7), (2, 7, 6), (3, 0, 4), (3, 4, 7)]
        self._add(pts, tris)

    def json(self, part):
        """Fits [part] (its dict) to the mesh's bounds and returns the
        mesh normalised to it."""
        assert 4 <= len(self.v) <= 256, (self.part, len(self.v))
        assert len(self.t) <= 512, (self.part, len(self.t))
        ox, oy, oz = self.at
        pts = [(x + ox, y + oy, z + oz) for x, y, z in self.v]
        lo = [min(p[i] for p in pts) for i in range(3)]
        hi = [max(p[i] for p in pts) for i in range(3)]
        size = [max(hi[i] - lo[i], .5) for i in range(3)]
        part['at'] = [round((lo[0] + hi[0]) / 2, 3), round((lo[1] + hi[1]) / 2, 3), round(lo[2], 3)]
        part['size'] = [round(x, 3) for x in size]
        sz = part['size']
        at = part['at']
        norm = [[min(1, max(0, round((x - at[0] + sz[0] / 2) / sz[0], 5))), min(1, max(0, round((y - at[1] + sz[1] / 2) / sz[1], 5))),
                 min(1, max(0, round((z - at[2]) / sz[2], 5)))] for x, y, z in pts]
        # Separate solids that touch share corner positions; the reader
        # wants every vertex distinct, so nudge repeats by one rounding step.
        seen = set()
        for i, p in enumerate(norm):
            while tuple(p) in seen:
                p = [round(p[0] + (1e-5 if p[0] < .5 else -1e-5), 5), p[1], p[2]]
            norm[i] = p
            seen.add(tuple(p))
        return {'part': self.part, 'vertices': norm, 'triangles': [list(t) for t in self.t]}


def cross(a, b):
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]


# ---------------------------------------------------------------- shapes

class Shape:
    def __init__(self, id, name, kind, size, palette, note, tags=()):
        self.s = {'v': 1, 'id': id, 'name': name, 'kind': kind, 'size': [round(x, 1) for x in size], 'basis': 'estimated',
                  'sources': [{'what': 'Generic store stock, typical size', 'seen': SEEN, 'note': note}],
                  'palette': palette, 'parts': []}
        if tags:
            self.s['tags'] = list(tags)
        self.meshes, self.profiles, self.rods, self.snaps = [], [], [], []

    def part(self, id, shape, at, size, color, **kw):
        p = {'id': id, 'shape': shape, 'at': [round(x, 2) for x in at], 'size': [round(x, 2) for x in size], 'color': color}
        for k, v in kw.items():
            if v is not None:
                p[k] = v
        self.s['parts'].append(p)
        return p

    def mesh(self, id, at, size, color):
        """A part carrying a mesh; returns the Mesh to fill, in mm relative
        to [at]. The part is fitted to the mesh when written."""
        p = self.part(id, 'box', at, size, color)
        m = Mesh(id, *size)
        m.at, m.dict = at, p
        self.meshes.append(m)
        return m

    def profile(self, part, outline, bevel=.12):
        self.profiles.append({'part': part, 'bevel': bevel, 'outline': [[round(x, 5), round(z, 5)] for x, z in outline]})

    def rod(self, part, path, diameter):
        self.rods.append({'part': part, 'diameter': round(diameter, 5), 'path': [[round(c, 5) for c in p] for p in path]})

    def write(self):
        s = dict(self.s)
        if self.snaps:
            s['snaps'] = self.snaps
        if self.profiles:
            s['x-pixel-profiles'] = self.profiles
        if self.rods:
            s['x-pixel-rods'] = self.rods
        if self.meshes:
            s['x-pixel-meshes'] = [m.json(m.dict) for m in self.meshes]
        assert len(s['parts']) <= 64, (s['id'], len(s['parts']))
        with open(os.path.join(LIB, s['id'] + '.json'), 'w') as f:
            json.dump(s, f, indent=1)
            f.write('\n')
        return s['id']


def circle(n=20, cx=.5, cz=.5, r=.5):
    return [(cx + r * math.cos(2 * math.pi * k / n), cz + r * math.sin(2 * math.pi * k / n)) for k in range(n)]


# ---------------------------------------------------------------- paint

def save_face(name, img):
    img.save(os.path.join(FACES, name + '.png'))


def wood_face(name, w, h, ramp='orange', lo=1, hi=3, seed=1, along='v', fine=False):
    """Pixel wood grain, 1 px per mm-ish (w x h px), lanes along `along`."""
    rnd = random.Random(seed)
    img = Image.new('RGBA', (w, h))
    px = img.load()
    cols = [rgb(ramp, s) for s in range(lo, hi + 1)]
    for y in range(h):
        for x in range(w):
            a, b = (x, y) if along == 'v' else (y, x)
            lane = int((a + 1.2 * math.sin(b / 41 + a / 97)) / 3)
            tone = (lane * 19 + int(b / 37) * 7) % 13
            k = 0 if tone < 3 else (len(cols) - 1 if tone > 10 else 1)
            if fine:
                # Spruce: the light colour with thin, sparse darker lines.
                k = len(cols) - 1 if (a % 5 != 0 or tone % 3) else 0
            if rnd.random() < .03:
                k = min(len(cols) - 1, k + 1)
            px[x, y] = cols[min(k, len(cols) - 1)] + (255,)
    save_face(name, img)


def burst_face(name, w, h, outline, centre_ramp=('amber', 3), mid=('orange', 2), edge=('orange', 0), seed=2):
    """A sunburst top: amber centre to dark edge, by distance from the
    body's middle, dithered between steps, with fine grain."""
    img = Image.new('RGBA', (w, h))
    px = img.load()
    steps = [rgb(*centre_ramp), rgb('amber', 2), rgb(*mid), rgb('orange', 1), rgb(*edge), rgb('warm', 0)]
    for y in range(h):
        for x in range(w):
            dx, dy = (x / w - .5) / .5, (y / h - .55) / .5
            dist = math.sqrt(dx * dx * .9 + dy * dy * .75)
            f = dist * 4.2 + .35 * math.sin(x / 2.1 + y / 9)
            k = int(f)
            frac = f - k
            if (x + 2 * y) % 4 < frac * 4:
                k += 1
            px[x, y] = steps[max(0, min(len(steps) - 1, k))] + (255,)
    save_face(name, img)


def tolex_face(name, w, h, base=('grey', 1), fleck=('grey', 2)):
    rnd = random.Random(5)
    img = Image.new('RGBA', (w, h), rgb(*base) + (255,))
    px = img.load()
    for y in range(h):
        for x in range(w):
            if (x * 7 + y * 13) % 11 == 0 or rnd.random() < .05:
                px[x, y] = rgb(*fleck) + (255,)
    save_face(name, img)


def grille_face(name, w, h, base=('grey', 1), thread=('grey', 3)):
    img = Image.new('RGBA', (w, h), rgb(*base) + (255,))
    px = img.load()
    for y in range(h):
        for x in range(w):
            if (x + y) % 3 == 0 and (x - y) % 5 != 0:
                px[x, y] = rgb(*thread) + (255,)
    save_face(name, img)


def slat_face(name, w, h):
    """Slatwall's painted melamine: near-white with faint speckle."""
    rnd = random.Random(9)
    img = Image.new('RGBA', (w, h), rgb('grey', 12) + (255,))
    px = img.load()
    for y in range(h):
        for x in range(w):
            if rnd.random() < .04:
                px[x, y] = rgb('grey', 11) + (255,)
    save_face(name, img)


# ---------------------------------------------------------------- fixtures

def slatwall():
    """A 2.4 m x 2.4 m slatwall panel: a back board, 16 raised slats 3 in
    on centre, and the dark T-grooves between them where hooks go."""
    W, D, H = 2400, 25, 2400
    sh = Shape('store-slatwall', 'Slatwall panel', 'wall-panel', (W, D, H), {'slat': 'grey.12', 'groove': 'grey.2', 'edge': 'grey.10'},
               'Typical 2.4 m slatwall panel: 3 in (76 mm) on centre, 19 mm slats over a 6 mm back, T-grooves 19 mm deep.',
               tags=['fixture', 'slatwall'])
    sh.part('back', 'box', (0, -D / 2 + 3, 0), (W, 6, H), 'groove')
    pitch = 150
    n = H // pitch
    for i in range(n):
        z = i * pitch + 22
        sh.part(f'slat-{i + 1}', 'box', (0, 3, z), (W, 19, pitch - 22), 'slat', faces={'front': 'panel:store-slat'})
    if H - n * pitch > 0:
        sh.part('cap', 'box', (0, 3, n * pitch), (W, 19, H - n * pitch), 'edge')
    sh.snaps.append({'id': 'wall', 'kind': 'wall', 'at': [0, -D / 2, H / 2], 'size': [W, H]})
    return sh.write()


def guitar_hanger():
    """A slatwall guitar hanger: a steel arm out of the groove to a short
    crossbar, then two padded prongs reaching forward either side of the
    neck. The neck drops between the prongs from the front and the
    headstock rests on their pads (top of the pads: z 50)."""
    W, D, H = 96, 120, 50
    sh = Shape('store-guitar-hanger', 'Guitar hanger', 'hanger', (W, D, H), {'steel': 'grey.4', 'pad': 'grey.1'},
               'Typical slatwall guitar hanger: 120 mm reach, prongs 72 mm apart.', tags=['fixture', 'fine detail'])
    sh.part('clip', 'box', (0, -D / 2 + 6, 6), (40, 12, 36), 'steel')
    m = sh.mesh('arm', (0, 0, 0), (W, D, H), 'steel')
    m.cylinder((0, -D / 2 + 12, 24), (0, -22, 24), 6, 10)
    m.cylinder((-42, -22, 24), (42, -22, 24), 5, 10)
    for k, x in enumerate((-42, 42)):
        p = sh.mesh(f'prong-{k + 1}', (0, 0, 0), (W, D, H), 'pad')
        p.cylinder((x, -22, 24), (x, D / 2 - 6, 43), 6, 10)
    return sh.write()


def s_body_outline():
    """A double-cutaway solid body seen from the front, normalised [x, z]
    (z up, the neck leaving the top between the horns): the bass-side horn
    reaches higher than the treble side, as on the common designs."""
    return [(.5, 0), (.66, .01), (.8, .05), (.91, .13), (.98, .25), (.99, .36), (.95, .46), (.9, .54), (.89, .61), (.92, .71),
            (.94, .81), (.92, .9), (.87, .95), (.8, .94), (.74, .88), (.68, .8), (.63, .76), (.6, .78), (.4, .78), (.36, .74),
            (.3, .8), (.23, .91), (.16, .99), (.09, 1), (.04, .94), (.04, .82), (.08, .7), (.11, .6), (.06, .5), (.01, .38),
            (.01, .26), (.07, .14), (.18, .05), (.33, .01)]


def dread_outline():
    """A dreadnought acoustic body: wide lower bout, a shallow waist, square
    shoulders, normalised [x, z] (z up)."""
    knots = [(0, .2), (.04, .36), (.12, .46), (.27, .5), (.42, .47), (.56, .39), (.64, .385), (.74, .41), (.84, .42), (.92, .39),
             (.97, .3), (1, .14)]

    def hw(z):
        for (z0, w0), (z1, w1) in zip(knots, knots[1:]):
            if z0 <= z <= z1:
                f = (z - z0) / (z1 - z0)
                f = f * f * (3 - 2 * f)
                return w0 + (w1 - w0) * f
        return knots[-1][1]

    zs = [k / 24 for k in range(25)]
    right = [(.5 + hw(z), z) for z in zs]
    left = [(.5 - hw(z), z) for z in reversed(zs)]
    pts = [(.5, 0)] + right[1:] + [(.5, 1)] + left[:-1]
    # drop exact repeats
    out = []
    for p in pts:
        p = (round(p[0], 4), round(p[1], 4))
        if not out or out[-1] != p:
            out.append(p)
    return out[:-1] if out[0] == out[-1] else out


def electric_guitar(id, name, finish, body_ramp, body_step, pick_color, note):
    W, D, H = 330, 60, 990
    pal = {'body': f'{body_ramp}.{body_step}', 'maple': 'amber.4', 'board': 'warm.0', 'chrome': 'grey.10', 'guard': pick_color,
           'pickup': 'grey.12' if pick_color != 'grey.12' else 'grey.1', 'steel': 'warm.4', 'nut': 'warm.5'}
    sh = Shape(id, name, 'guitar', (W, D, H), pal, note, tags=['guitar', 'instrument', 'six string', 'fine detail'])
    body_face = f'{id}-top'
    if finish == 'burst':
        burst_face(body_face, 160, 230, s_body_outline())
    else:
        img = Image.new('RGBA', (160, 230), rgb(body_ramp, body_step) + (255,))
        pxl = img.load()
        for y in range(230):
            for x in range(160):
                if (x * 3 + y) % 47 == 0:
                    pxl[x, y] = rgb(body_ramp, min(body_step + 1, len(PALETTE[body_ramp]) - 1)) + (255,)
        save_face(body_face, img)
    sh.part('body', 'box', (0, 0, 0), (W, 44, 440), 'body', faces={'front': f'panel:{body_face}', 'back': f'panel:{body_face}'})
    sh.profile('body', s_body_outline(), .14)
    sh.part('guard', 'box', (-6, 22, 96), (168, 3, 250), 'guard')
    guard = [(.12, .08), (.55, 0), (.88, .14), (1, .42), (.9, .7), (.68, .96), (.5, 1), (.38, .9), (.3, .66), (.12, .55), (0, .32)]
    sh.profile('guard', guard, .05)
    sh.part('neck', 'box', (0, 2, 400), (56, 22, 470), 'maple')
    sh.part('fingerboard', 'rbox', (0, 16, 400), (54, 6, 470), 'board', r=1, taper=.82)
    sh.part('headstock', 'box', (6, 4, 860), (90, 14, 130), 'maple')
    sh.profile('headstock', [(.3, 0), (.62, 0), (.66, .15), (.6, .35), (.58, .6), (.62, .82), (.55, .97), (.35, 1), (.12, .95), (0, .85), (.05, .7), (.2, .55), (.25, .3)], .15)
    sh.part('nut', 'box', (0, 18, 868), (44, 4, 5), 'nut')
    for i, z in enumerate((120, 200, 280)):
        sh.part(f'pickup-{i + 1}', 'rbox', (0, 23, z), (70, 5, 18), 'pickup', r=2)
    sh.part('bridge', 'rbox', (0, 22, 70), (80, 6, 34), 'chrome', r=2)
    m = sh.mesh('controls', (40, 20, 40), (120, 12, 140), 'chrome')
    for (x, z) in ((10, 20), (30, 50), (50, 80)):
        m.cylinder((x, 0, z), (x, 5, z), 8, 12)
        m.cylinder((x, 5, z), (x, 6, z), 6.5, 12)
    t = sh.mesh('tuners', (6, -2, 862), (116, 34, 128), 'chrome')
    for k in range(6):
        z = 14 + k * 18
        t.cylinder((-38, -6, z), (-38, 10, z), 4, 8)
        t.box((-54, -12, z - 5), (-42, -2, z + 5))
    sh.part('strings', 'box', (0, 20, 60), (50, 10, 812), 'steel')
    for k in range(6):
        x0 = .18 + k * .128
        x1 = .3 + k * .08
        sh.rod('strings', [[x0, .5, .01], [x1, .5, .99]], .12 - k * .012)
    sh.part('strap-button', 'cylinder', (0, 0, 0), (12, 12, 4), 'chrome', sides=12)
    # Hung by the neck just under the headstock, which rests on the yoke.
    sh.snaps.append({'id': 'hang', 'kind': 'wall', 'at': [0, 0, 856], 'size': [60, 40]})
    return sh.write()


def acoustic_guitar(id, name, top_ramp, top_step, side_ramp, side_step, note, burst=False):
    W, D, H = 400, 120, 1030
    pal = {'top': f'{top_ramp}.{top_step}', 'sides': f'{side_ramp}.{side_step}', 'board': 'warm.0', 'hole': 'grey.0', 'bridge': 'warm.0',
           'binding': 'warm.5', 'steel': 'warm.4', 'gold': 'amber.3', 'neck': f'{side_ramp}.{side_step}'}
    sh = Shape(id, name, 'guitar', (W, D, H), pal, note, tags=['guitar', 'instrument', 'acoustic', 'fine detail'])
    top_face = f'{id}-top'
    if burst:
        burst_face(top_face, 200, 250, dread_outline())
    else:
        wood_face(top_face, 200, 250, top_ramp, max(0, top_step - 1), top_step, seed=7, fine=top_step >= 4)
    wood_face(f'{id}-sides', 120, 250, side_ramp, max(0, side_step - 1), min(side_step + 1, len(PALETTE[side_ramp]) - 1), seed=3)
    sh.part('body', 'box', (0, -8, 0), (W, 104, 500), 'sides', faces={'front': f'panel:{top_face}', 'back': f'panel:{id}-sides'})
    sh.profile('body', dread_outline(), .06)
    sh.part('rosette', 'box', (0, 45, 300), (110, 2, 110), 'binding')
    sh.profile('rosette', circle(24), .02)
    sh.part('soundhole', 'box', (0, 44, 310), (90, 6, 90), 'hole')
    sh.profile('soundhole', circle(24), .02)
    sh.part('bridge', 'rbox', (0, 44, 110), (150, 10, 28), 'bridge', r=4)
    sh.part('saddle', 'box', (0, 52, 128), (76, 4, 4), 'binding')
    sh.part('neck', 'box', (0, 20, 490), (54, 24, 400), 'neck')
    sh.part('fingerboard', 'rbox', (0, 34, 490), (52, 6, 400), 'board', r=1, taper=.84)
    sh.part('headstock', 'box', (0, 22, 890), (84, 16, 140), 'neck')
    sh.profile('headstock', [(.1, 0), (.9, 0), (1, .9), (.75, 1), (.5, .92), (.25, 1), (0, .9)], .1)
    t = sh.mesh('tuners', (0, 6, 900), (140, 40, 120), 'gold')
    for k in range(3):
        z = 20 + k * 36
        for side in (-1, 1):
            t.cylinder((side * 44, 0, z), (side * 60, 0, z), 4, 8)
            t.box((side * 60 - 6 if side > 0 else -66, -8, z - 7), (side * 60 + 6 if side > 0 else -54, 8, z + 7))
    sh.part('strings', 'box', (0, 50, 120), (52, 12, 790), 'steel')
    for k in range(6):
        sh.rod('strings', [[.12 + k * .152, .5, .01], [.2 + k * .12, .5, .99]], .11 - k * .01)
    sh.snaps.append({'id': 'hang', 'kind': 'wall', 'at': [0, 0, 886], 'size': [60, 40]})
    return sh.write()


def glass_case():
    """A lit glass display case: black plinth, aluminium frame, clear top,
    front, sides and back, two glass shelves and an LED strip under the
    top. 1.8 m x 0.55 m, 1 m high."""
    W, D, H = 1800, 550, 1000
    pal = {'plinth': 'grey.1', 'frame': 'grey.9', 'glass': 'cyan.3', 'led': 'grey.13', 'floor': 'grey.11'}
    sh = Shape('store-glass-case', 'Lit glass display case', 'display-case', (W, D, H), pal,
               'Typical retail showcase: 1.8 m long, 550 mm deep, 1 m high, aluminium frame, 5 mm glass, LED strip.',
               tags=['fixture', 'display', 'led strip', 'fine detail'])
    sh.part('plinth', 'box', (0, 0, 0), (W, D, 120), 'plinth')
    sh.part('deck', 'box', (0, 0, 120), (W - 20, D - 20, 12), 'floor')
    # Corner posts and the top and kick rails, each its own solid.
    for i, x in enumerate((-W / 2 + 10, W / 2 - 10)):
        for j, y in enumerate((-D / 2 + 10, D / 2 - 10)):
            sh.part(f'post-{i * 2 + j + 1}', 'box', (x, y, 120), (20, 20, H - 120), 'frame')
    sh.part('rail-front', 'box', (0, D / 2 - 10, H - 20), (W - 40, 20, 20), 'frame')
    sh.part('rail-back', 'box', (0, -D / 2 + 10, H - 20), (W - 40, 20, 20), 'frame')
    sh.part('rail-left', 'box', (-W / 2 + 10, 0, H - 20), (20, D - 40, 20), 'frame')
    sh.part('rail-right', 'box', (W / 2 - 10, 0, H - 20), (20, D - 40, 20), 'frame')
    sh.part('kick-rail', 'box', (0, D / 2 - 10, 120), (W - 40, 20, 20), 'frame')
    sh.part('glass-front', 'panel', (0, D / 2 - 6, 140), (W - 40, 5, H - 160), 'glass', faces={'all': 'clear'})
    sh.part('glass-back', 'panel', (0, -D / 2 + 6, 140), (W - 40, 5, H - 160), 'glass', faces={'all': 'clear'})
    sh.part('glass-left', 'panel', (-W / 2 + 6, 0, 140), (5, D - 40, H - 160), 'glass', faces={'all': 'clear'})
    sh.part('glass-right', 'panel', (W / 2 - 6, 0, 140), (5, D - 40, H - 160), 'glass', faces={'all': 'clear'})
    sh.part('glass-top', 'panel', (0, 0, H - 6), (W - 40, D - 40, 6), 'glass', faces={'all': 'clear'})
    for i, z in enumerate((440, 720)):
        sh.part(f'shelf-{i + 1}', 'panel', (0, 0, z), (W - 60, D - 60, 6), 'glass', faces={'all': 'clear'})
        sh.part(f'shelf-{i + 1}-clips', 'box', (0, -D / 2 + 26, z - 8), (W - 40, 12, 8), 'frame')
    sh.part('led', 'box', (0, D / 2 - 24, H - 26), (W - 60, 10, 6), 'led', faces={'bottom': 'light'})
    sh.snaps.append({'id': 'deck', 'kind': 'surface', 'at': [0, 0, 132], 'size': [W - 40, D - 40]})
    sh.snaps.append({'id': 'shelf-1', 'kind': 'surface', 'at': [0, 0, 446], 'size': [W - 60, D - 60]})
    sh.snaps.append({'id': 'shelf-2', 'kind': 'surface', 'at': [0, 0, 726], 'size': [W - 60, D - 60]})
    return sh.write()


def pedal(id, name, ramp, step, knobs=3):
    W, D, H = 72, 124, 52
    sh = Shape(id, name, 'pedal', (W, D, H), {'case': f'{ramp}.{step}', 'knob': 'grey.1', 'metal': 'grey.10', 'jack': 'grey.0', 'led': 'red.3'},
               'Typical compact effects pedal: 72 x 124 x 52 mm with knobs.', tags=['pedal', 'effects', 'fine detail'])
    sh.part('case', 'wedge', (0, 0, 0), (W, D, 40), 'case', low=.75)
    m = sh.mesh('knobs', (0, 0, 0), (W, D, H), 'knob')
    xs = [-22, 0, 22][:knobs] if knobs == 3 else [-15, 15]
    for x in xs:
        m.cylinder((x, -36, 38), (x, -36, 50), 7, 12)
    s = sh.mesh('switch', (0, 0, 0), (W, D, H), 'metal')
    s.cylinder((0, 30, 30), (0, 30, 40), 9, 12)
    s.cylinder((0, 30, 40), (0, 30, 46), 6, 12)
    j = sh.mesh('jacks', (0, 0, 0), (W, D, H), 'jack')
    j.box((-W / 2, -30, 12), (-W / 2 + 3, -14, 28))
    j.box((W / 2 - 3, -30, 12), (W / 2, -14, 28))
    sh.part('led', 'cylinder', (0, -6, 36), (5, 5, 4), 'led', sides=8)
    return sh.write()


def practice_amp(id, name, W=300, D=180, H=280, cloth=('grey', 3), panel_ramp=('grey', 2)):
    pal = {'tolex': 'grey.1', 'cloth': f'{cloth[0]}.{cloth[1]}', 'panel': f'{panel_ramp[0]}.{panel_ramp[1]}', 'knob': 'grey.11', 'corner': 'grey.6', 'handle': 'grey.0'}
    sh = Shape(id, name, 'amp', (W, D, H), pal, f'Typical small practice combo: {W} x {D} x {H} mm.', tags=['amp', 'combo', 'fine detail'])
    tolex_face('store-tolex', 64, 64)
    grille_face(f'{id}-cloth', 96, 96, base=(cloth[0], max(0, cloth[1] - 1)), thread=cloth)
    sh.part('cabinet', 'rbox', (0, 0, 0), (W, D, H), 'tolex', r=8, faces={'left': 'panel:store-tolex', 'right': 'panel:store-tolex', 'back': 'panel:store-tolex'})
    sh.part('baffle', 'box', (0, D / 2 - 4, 16), (W - 32, 8, H - 90), 'cloth', faces={'front': f'panel:{id}-cloth'})
    sh.part('control-panel', 'box', (0, D / 2 - 16, H - 66), (W - 32, 10, 50), 'panel')
    m = sh.mesh('knobs', (0, 0, 0), (W, D, H), 'knob')
    for k in range(5):
        x = -W / 2 + 50 + k * (W - 100) / 4
        m.cylinder((x, D / 2 - 12, H - 41), (x, D / 2 - 1, H - 41), 8, 12)
    hd = sh.mesh('handle', (0, 0, 0), (W, D, H), 'handle')
    hd.box((-55, -12, H - 1), (55, 12, H))
    sh.s['size'][2] = H
    return sh.write()


# ---------------------------------------------------------------- racks

U = 44.45
RACK_W = 482.6


def rack_cabinet():
    """A wood-veneer rack cabinet on casters, like the ones music stores
    stand their rack gear in: 18 U of open rails with real holes, a shelf
    bay on top, walnut sides, black top, base and rails."""
    W, D, H = 600, 560, 1420
    pal = {'walnut': 'orange.1', 'black': 'grey.1', 'rail': 'grey.2', 'hole': 'grey.0', 'wheel': 'grey.0', 'steel': 'grey.7'}
    sh = Shape('store-rack-cabinet-18u', 'Rack cabinet · 18U on casters', 'rack', (W, D, H), pal,
               'Typical 18U wood-veneer rack cabinet on casters: 600 mm wide, 560 deep, 1.42 m tall with an open shelf bay on top.',
               tags=['rack', '18u', 'open-frame', 'fine detail'])
    wood_face('store-walnut', 140, 320, 'orange', 0, 2, seed=11)
    base = 110
    side_t = 19
    sh.part('left-side', 'box', (-W / 2 + side_t / 2, 0, base), (side_t, D, H - base), 'walnut', faces={'left': 'panel:store-walnut', 'right': 'panel:store-walnut', 'front': 'wood'})
    sh.part('right-side', 'box', (W / 2 - side_t / 2, 0, base), (side_t, D, H - base), 'walnut', faces={'left': 'panel:store-walnut', 'right': 'panel:store-walnut', 'front': 'wood'})
    sh.part('top', 'box', (0, 0, H - 22), (W, D, 22), 'black')
    sh.part('bottom', 'box', (0, 0, base), (W - 2 * side_t, D, 22), 'black')
    sh.part('base-frame', 'box', (0, 0, 70), (W - 30, D - 30, 40), 'black')
    sh.part('back', 'box', (0, -D / 2 + 6, base + 22), (W - 2 * side_t, 12, H - base - 44), 'black')
    # The shelf bay: a divider shelf above the rails.
    rails_top = base + 22 + 18 * U
    sh.part('bay-shelf', 'box', (0, 0, rails_top), (W - 2 * side_t, D - 40, 18), 'black')
    sh.part('bay-back', 'box', (0, -D / 2 + 14, rails_top + 18), (W - 2 * side_t, 8, H - 22 - rails_top - 18), 'walnut', faces={'front': 'panel:store-walnut'})
    # Rails: front and rear pairs, 16 mm faces, holes painted as dark
    # squares at 1/2-5/8-5/8 in spacing on a 1 px per mm face.
    rail_face('store-rail-holes', int(18 * U))
    for name, y in (('front', D / 2 - 40), ('rear', -D / 2 + 60)):
        for side, x in (('left', -RACK_W / 2 + 9), ('right', RACK_W / 2 - 9)):
            sh.part(f'{name}-{side}-rail', 'box', (x, y, base + 22), (18, 3, 18 * U), 'rail', faces={'front': 'panel:store-rail-holes', 'back': 'panel:store-rail-holes'})
            sh.part(f'{name}-{side}-rail-web', 'box', (x - (8 if side == 'left' else -8), y - 18, base + 22), (2, 34, 18 * U), 'rail')
    # Casters: swivel plate, fork and a wheel on its side.
    c = sh.mesh('casters', (0, 0, 0), (W, D, 110), 'steel')
    wh = sh.mesh('wheels', (0, 0, 0), (W, D, 110), 'wheel')
    for x in (-W / 2 + 60, W / 2 - 60):
        for y in (-D / 2 + 60, D / 2 - 60):
            c.box((x - 40, y - 40, 96), (x + 40, y + 40, 104))
            c.cylinder((x, y, 82), (x, y, 96), 12, 10)
            c.box((x - 26, y - 22, 40), (x - 20, y + 22, 82))
            c.box((x + 20, y - 22, 40), (x + 26, y + 22, 82))
            wh.cylinder((x - 18, y, 38), (x + 18, y, 38), 38, 14)
    sh.snaps.append({'id': 'bay', 'kind': 'surface', 'at': [0, 0, rails_top + 18], 'size': [W - 2 * side_t, D - 40]})
    sh.snaps.append({'id': 'top', 'kind': 'surface', 'at': [0, 0, H], 'size': [W, D]})
    sh.snaps.append({'id': 'rails', 'kind': 'rack', 'at': [0, D / 2 - 40, base + 22], 'size': [RACK_W, 18 * U]})
    return sh.write()


def rail_face(name, h):
    """A rack rail's face, 18 px wide, h px tall (1 px per mm): EIA holes
    (square cage-nut holes) at 6.35, 22.25, 38.1 mm in every unit."""
    img = Image.new('RGBA', (18, h), rgb('grey', 2) + (255,))
    pxl = img.load()
    for u in range(int(h / U) + 1):
        for off in (6.35, 22.25, 38.1):
            zc = h - (u * U + off)
            for y in range(int(zc - 4.5), int(zc + 4.5)):
                for x in range(5, 14):
                    if 0 <= y < h:
                        pxl[x, y] = rgb('grey', 0) + (255,)
            for x in range(5, 14):
                yy = int(zc - 5)
                if 0 <= yy < h:
                    pxl[x, yy] = rgb('grey', 4) + (255,)
    save_face(name, img)


def rack_unit(id, name, units, depth, kind, build, note):
    """A 19 in rack unit: chassis behind, faceplate with ears and four
    screws in the ears, then whatever `build` adds to the front."""
    H = units * U - 0.8
    # Controls stand up to 20 mm proud of the faceplate.
    W, D = RACK_W, depth + 44
    front = D / 2 - 20
    pal = {'face': 'grey.2', 'chassis': 'grey.3', 'screw': 'grey.9', 'knob': 'grey.1', 'cap': 'grey.10', 'handle': 'grey.8',
           'vent': 'grey.0', 'lcd': 'cyan.1', 'lit': 'cyan.3', 'led': 'green.3', 'red': 'red.3', 'jack': 'grey.0', 'silver': 'grey.10'}
    sh = Shape(id, name, kind, (W, D, H), pal, note, tags=['rack unit', f'{units}u', 'fine detail'])
    sh.part('chassis', 'box', (0, front - 4 - depth / 2, 0.4), (430, depth, H - 0.8), 'chassis')
    sh.part('faceplate', 'box', (0, front - 2, 0), (W, 4, H), 'face')
    s = sh.mesh('screws', (0, front, 0), (W, 8, H), 'screw')
    for x in (-W / 2 + 8, W / 2 - 8):
        for z in ([6.35, units * U - 6.35] if units > 1 else [6.35 + 15.9]):
            s.cylinder((x, -3, z), (x, 2.5, z), 4.8, 10)
    build(sh, W, front, H)
    return sh.write()


def _power_amp(sh, W, f, H):
    k = sh.mesh('knobs', (0, f, 0), (W, 30, H), 'knob')
    for x in (-70, 70):
        k.cylinder((x, -15, H / 2), (x, -4, H / 2), 16, 16)
        k.cylinder((x, -4, H / 2), (x, 4, H / 2), 13, 16)
    hd = sh.mesh('handles', (0, f, 0), (W, 30, H), 'handle')
    for x in (-W / 2 + 30, W / 2 - 30):
        hd.box((x - 5, -15, 10), (x + 5, 12, 18))
        hd.box((x - 5, -15, H - 18), (x + 5, 12, H - 10))
        hd.box((x - 5, 6, 18), (x + 5, 12, H - 18))
    v = sh.mesh('vents', (0, f, 0), (W, 30, H), 'vent')
    for side in (-1, 1):
        x0 = side * 120
        for kk in range(7):
            z = 14 + kk * (H - 28) / 7
            v.box((x0 - 60, -15, z), (x0 + 60, -13.5, z + (H - 28) / 7 * .55))
    sh.part('power', 'box', (0, f + 1, H / 2 - 8), (20, 4, 16), 'red')
    sh.part('led-l', 'box', (-26, f + 1, H / 2 + 14), (5, 3, 3), 'led')
    sh.part('led-r', 'box', (26, f + 1, H / 2 + 14), (5, 3, 3), 'led')


def _wireless(sh, W, f, H):
    for i, x in enumerate((-110, 110)):
        sh.part(f'lcd-{i + 1}', 'box', (x, f - 1, H / 2 - 9), (90, 3, 18), 'lcd')
        sh.part(f'lcd-{i + 1}-bars', 'box', (x - 20, f + 1, H / 2 - 5), (36, 1, 8), 'lit')
    k = sh.mesh('knobs', (0, f, 0), (W, 30, H), 'knob')
    for x in (-200, -30, 30, 200):
        k.cylinder((x, -15, H / 2), (x, -4, H / 2), 9, 14)
        k.cylinder((x, -4, H / 2), (x, 2, H / 2), 7.5, 14)
    j = sh.mesh('antennas', (0, f, 0), (W, 30, H), 'cap')
    for x in (-160, 160):
        j.cylinder((x, -15, H / 2), (x, -6, H / 2), 6, 10)


def _mixer(sh, W, f, H):
    for row in range(2):
        k = sh.mesh(f'knobs-{row + 1}', (0, f, 0), (W, 30, H), 'knob' if row == 0 else 'cap')
        z = H * (.3 + row * .42)
        for col in range(8):
            x = -170 + col * 40
            k.cylinder((x, -15, z), (x, 2, z), 6.5, 10)
    j = sh.mesh('jacks', (0, f, 0), (W, 30, H), 'jack')
    for x in (180, 200):
        for z in (H * .3, H * .7):
            j.cylinder((x, -15, z), (x, -12, z), 6, 10)
    sh.part('meter', 'box', (150, f + 1, H * .3), (8, 3, H * .45), 'led')


def _eq(sh, W, f, H):
    s = sh.mesh('sliders', (0, f, 0), (W, 30, H), 'vent')
    for col in range(15):
        x = -170 + col * 22
        s.box((x - 1.5, -15, 10), (x + 1.5, -13.6, H - 10))
    c = sh.mesh('caps', (0, f, 0), (W, 30, H), 'silver')
    for col in range(15):
        x = -170 + col * 22
        z = H / 2 + 14 * math.sin(col * .9)
        c.box((x - 5, -14, z - 4), (x + 5, -5, z + 4))
    sh.part('power', 'box', (200, f + 1, H / 2 - 6), (14, 4, 12), 'red')


# ---------------------------------------------------------------- lights

def track_light():
    """A 2 m ceiling track with five spotlight cans tilted toward its
    front (point the front at the wall they light)."""
    W, D, H = 2000, 260, 260
    sh = Shape('store-track-light', 'Track lights · 5 spots', 'ceiling-light', (W, D, H), {'track': 'grey.1', 'can': 'grey.1', 'rim': 'grey.3'},
               'Typical 2 m ceiling track with five 75 mm spotlight cans on short stems.', tags=['lamp', 'spotlight', 'fixture'])
    sh.part('track', 'box', (0, -D / 2 + 20, H - 30), (W, 40, 30), 'track')
    for k in range(5):
        x = -W / 2 + 200 + k * 400
        sh.part(f'stem-{k + 1}', 'box', (x, -D / 2 + 26, H - 110), (14, 14, 80), 'rim')
        sh.part(f'can-{k + 1}', 'rbox', (x, -D / 2 + 70, 20), (80, 80, 150), 'can', r=30, lean=32, faces={'bottom': 'light'})
    return sh.write()


def pendant():
    """A warehouse pendant: a cord from the ceiling, a dome shade and the
    lit bulb under it."""
    W, D, H = 420, 420, 1100
    sh = Shape('store-pendant', 'Pendant lamp', 'ceiling-light', (W, D, H), {'cord': 'grey.0', 'shade': 'grey.12', 'inside': 'grey.10', 'cap': 'grey.2'},
               'Typical 420 mm dome pendant on a 0.8 m cord.', tags=['lamp', 'pendant', 'fixture'])
    sh.part('cord', 'cylinder', (0, 0, 300), (8, 8, H - 300), 'cord', sides=6)
    sh.part('cap', 'cylinder', (0, 0, 250), (70, 70, 60), 'cap', sides=12)
    sh.part('shade', 'cylinder', (0, 0, 40), (W, D, 220), 'shade', sides=20, taper=.3)
    sh.part('bulb', 'cylinder', (0, 0, 30), (150, 150, 14), 'inside', sides=16, faces={'bottom': 'light'})
    return sh.write()


def truss_ring():
    """A circular box truss hung from the ceiling: three aluminium chords
    in a triangle, zigzag webbing between them, and six spots under it."""
    R, T = 1500, 300
    W = D = 2 * (R + T / 2) + 100
    H = 420
    sh = Shape('store-truss-ring', 'Truss ring', 'truss', (W, D, H), {'alu': 'grey.10', 'can': 'grey.1', 'cable': 'grey.6'},
               'Typical 3 m circular triangle truss (290 mm, 50 mm chords) with six spots.', tags=['lamp', 'spotlight', 'fixture'])
    sh.part('chords', 'box', (0, 0, 60), (W, D, H - 60), 'alu')
    import math as m

    def ring(r, z, a0, a1, n=8):
        return [[.5 + r * m.cos(a0 + (a1 - a0) * k / (n - 1)) / W, .5 + r * m.sin(a0 + (a1 - a0) * k / (n - 1)) / D, (z - 60) / (H - 60)] for k in range(n)]

    dia = 50 / (H - 60)
    for (r, z) in ((R, H - 25), (R - T / 2, 85), (R + T / 2, 85)):
        for half in range(2):
            a0 = half * m.pi
            sh.rod('chords', ring(r, z, a0 - .02, a0 + m.pi + .02), dia * .9)
    # Webbing: zigzag between the top chord and each bottom chord.
    n = 9
    for k in range(n):
        a = 2 * m.pi * k / n
        b = 2 * m.pi * (k + .5) / n
        top = [.5 + R * m.cos(a) / W, .5 + R * m.sin(a) / D, 1 - 25 / (H - 60)]
        for rr in (R - T / 2, R + T / 2):
            low = [.5 + rr * m.cos(b) / W, .5 + rr * m.sin(b) / D, (85 - 60) / (H - 60)]
            if len(sh.rods) < 24:
                sh.rod('chords', [top, low], dia * .5)
    for k in range(6):
        a = 2 * m.pi * k / 6 + .3
        x, y = R * m.cos(a), R * m.sin(a)
        sh.part(f'spot-{k + 1}', 'rbox', (x, y, 0), (70, 70, 60), 'can', r=25, faces={'bottom': 'light'})
    return sh.write()


def ceiling_beam():
    """A black open-web steel joist under the roof deck."""
    W, D, H = 5000, 120, 300
    sh = Shape('store-ceiling-joist', 'Ceiling joist', 'beam', (W, D, H), {'steel': 'grey.1'},
               'Typical open-web steel joist, 300 mm deep, in 5 m sections.', tags=['fixture'])
    sh.part('top-chord', 'box', (0, 0, H - 40), (W, D, 40), 'steel')
    sh.part('bottom-chord', 'box', (0, 0, 0), (W, D, 40), 'steel')
    for k in range(12):
        x = -W / 2 + 300 + k * 400
        sh.part(f'web-{k + 1}', 'box', (x, 0, 40), (30, 40, H - 80), 'steel')
    return sh.write()


def main():
    os.makedirs(FACES, exist_ok=True)
    slat_face('store-slat', 64, 64)
    made = [slatwall(), guitar_hanger(), glass_case(), rack_cabinet(), track_light(), pendant(), truss_ring(), ceiling_beam()]
    made.append(electric_guitar('store-electric-burst', 'Electric guitar · sunburst', 'burst', 'orange', 1, 'grey.12',
                                'Typical double-cutaway solid body: 330 mm wide, 990 mm long, 44 mm thick.'))
    made.append(electric_guitar('store-electric-black', 'Electric guitar · black', 'solid', 'grey', 1, 'grey.12',
                                'Typical double-cutaway solid body: 330 mm wide, 990 mm long, 44 mm thick.'))
    made.append(electric_guitar('store-electric-red', 'Electric guitar · red', 'solid', 'red', 2, 'grey.1',
                                'Typical double-cutaway solid body: 330 mm wide, 990 mm long, 44 mm thick.'))
    made.append(electric_guitar('store-electric-blue', 'Electric guitar · blue', 'solid', 'blue', 2, 'grey.1',
                                'Typical double-cutaway solid body: 330 mm wide, 990 mm long, 44 mm thick.'))
    made.append(acoustic_guitar('store-acoustic-natural', 'Acoustic guitar · natural', 'amber', 4, 'orange', 1,
                                'Typical dreadnought: 400 mm lower bout, 1030 mm long, 120 mm deep.'))
    made.append(acoustic_guitar('store-acoustic-burst', 'Acoustic guitar · sunburst', 'amber', 3, 'orange', 0,
                                'Typical dreadnought: 400 mm lower bout, 1030 mm long, 120 mm deep.', burst=True))
    made.append(acoustic_guitar('store-acoustic-mahogany', 'Acoustic guitar · mahogany', 'orange', 1, 'orange', 0,
                                'Typical dreadnought: 400 mm lower bout, 1030 mm long, 120 mm deep.'))
    for (id, name, ramp, step) in (('store-pedal-drive', 'Overdrive pedal', 'amber', 3), ('store-pedal-delay', 'Delay pedal', 'blue', 3),
                                   ('store-pedal-fuzz', 'Fuzz pedal', 'red', 2), ('store-pedal-chorus', 'Chorus pedal', 'cyan', 2),
                                   ('store-pedal-tuner', 'Tuner pedal', 'grey', 1), ('store-pedal-boost', 'Boost pedal', 'lime', 2)):
        made.append(pedal(id, name, ramp, step, 2 if 'tuner' in id or 'boost' in id else 3))
    made.append(practice_amp('store-practice-amp', 'Practice amp · 10 W'))
    made.append(practice_amp('store-practice-amp-orange', 'Practice amp · orange', cloth=('orange', 2), panel_ramp=('grey', 1)))
    made.append(rack_unit('store-power-amp-2u', 'Power amplifier · 2U', 2, 380, 'amplifier', _power_amp,
                          'Typical 2U stereo power amp: 19 in, 380 mm deep, front handles, two gain knobs, vents.'))
    made.append(rack_unit('store-wireless-1u', 'Dual wireless receiver · 1U', 1, 250, 'receiver', _wireless,
                          'Typical 1U dual wireless receiver: two displays, volume and channel knobs, front antenna ports.'))
    made.append(rack_unit('store-mixer-1u', 'Rack mixer · 1U', 1, 200, 'mixer', _mixer,
                          'Typical 1U line mixer: two rows of eight knobs, jacks, a level meter.'))
    made.append(rack_unit('store-eq-2u', 'Graphic EQ · 2U', 2, 220, 'eq', _eq,
                          'Typical 2U 15-band graphic EQ: sliders with caps.'))
    print('\n'.join(made))


if __name__ == '__main__':
    main()
