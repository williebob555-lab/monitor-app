#!/usr/bin/env python3
"""Wilson's own octagonal acoustic panel: two hang on the wall above his
corner desk. He built them, so there is no maker drawing; this follows his
room photo (private, not in this public repository):
  - an irregular octagon frame, dark grey, a square with its four corners
    cut at 45 degrees;
  - a black fabric panel with well-rounded corners, smaller than the
    frame's opening, held in it by cord laced zigzag from the panel's edge
    to the frame;
  - a dark stained wooden plate in the middle of the panel with a screw at
    each corner (the hanging point).
Every size is estimated from the photo against his 30 in desk height and
says so in the shape's sources.

Run: python3 lite/shapes/equipment/make_acoustic_panel.py
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_desk import check_closed, orient, part, save_shape  # noqa: E402
from meshes import Mesh  # noqa: E402

SEEN = '2026-12-07'
SIZE = 960.0        # frame, across and tall
CUT = 200.0         # 45 degree corner cut, along each edge
BAR = 65.0          # frame bar, face width
FRAME_D = 40.0
PANEL = 720.0       # fabric panel, square
PANEL_R = 120.0     # its corner radius
PANEL_D = 50.0
PLATE_W, PLATE_H, PLATE_D = 160.0, 235.0, 12.0
D = FRAME_D + 15 + PLATE_D + 3      # frame on the wall, panel proud of it, plate and screw heads on the panel
Y0 = -D / 2


def octagon(half, k):
    """The octagon |x| <= half, |z| <= half, |x| + |z| <= k, counter-
    clockwise in (x, z) from the right edge's top."""
    e = k - half
    return [(half, e), (e, half), (-e, half), (-half, e), (-half, -e), (-e, -half), (e, -half), (half, -e)]


def frame_mesh():
    h = SIZE / 2
    k = 2 * h - CUT
    outer = octagon(h, k)
    inner = octagon(h - BAR, k - BAR * math.sqrt(2))
    m = Mesh()
    y0, y1 = Y0, Y0 + FRAME_D
    for y in (y0, y1):
        for (x, z) in outer + inner:
            m.v.append((x, y, h + z))
    o_b, i_b, o_f, i_f = 0, 8, 16, 24
    tris = []
    for i in range(8):
        j = (i + 1) % 8
        tris += [(o_f + i, o_f + j, i_f + j), (o_f + i, i_f + j, i_f + i)]     # front ring
        tris += [(o_b + i, i_b + j, o_b + j), (o_b + i, i_b + i, i_b + j)]     # back ring
        tris += [(o_b + i, o_b + j, o_f + j), (o_b + i, o_f + j, o_f + i)]     # outer wall
        tris += [(i_b + i, i_f + j, i_b + j), (i_b + i, i_f + i, i_f + j)]     # inner wall
    orient(m, 0, tris)
    check_closed(m, 'frame')
    return m


def rounded_square(w, r, steps=8, h=None):
    """Outline of a rounded rectangle as fractions of its box, counter-clockwise."""
    h = w if h is None else h
    pts = []
    cx_, cz_ = w / 2 - r, h / 2 - r
    for (cx, cz, a0) in ((cx_, -cz_, -90), (cx_, cz_, 0), (-cx_, cz_, 90), (-cx_, -cz_, 180)):
        for i in range(steps + 1):
            a = math.radians(a0 + 90 * i / steps)
            pts.append((cx + r * math.cos(a), cz + r * math.sin(a)))
    return [[round(x / w + .5, 4), round(z / h + .5, 4)] for (x, z) in pts]


def lacing():
    """Cord zigzag from the fabric's edge to the frame's inner edge, two
    runs a side (about seven Vs, as in the photo), as fractions of the
    lacing part's box (the frame's size)."""
    h = SIZE / 2
    edge_in = PANEL / 2 - 10           # cord passes round the fabric frame
    edge_out = h - BAR + 5             # to screws in the frame's inner edge
    span = PANEL - 2 * PANEL_R         # the panel's straight run
    rods = []
    for side in range(4):
        for run in range(2):
            path = []
            for i in range(8):
                along = -span / 2 + span * (run * 7 + i) / 14
                across = edge_in if i % 2 == 0 else edge_out
                x, z = (across, along) if side % 2 == 0 else (along, across)
                if side >= 2:
                    x, z = -x, -z
                path.append([round(x / SIZE + .5, 4), .5, round(z / SIZE + .5, 4)])
            rods.append({'part': 'lacing', 'diameter': .25, 'path': path})
    return rods


def screw(i, x, z):
    m = Mesh()
    m.prism_y(x, z, 6, Y0 + FRAME_D + 15 + PLATE_D, Y0 + FRAME_D + 15 + PLATE_D + 3, sides=8, r1=4.5)
    check_closed(m, f'screw-{i}')
    return m


def panel():
    parts, meshes = [], []
    m = frame_mesh()
    at, size, entry = m.attach('frame')
    parts.append(part('frame', 'box', at, size, 'frame'))
    meshes.append(entry)
    fy0 = Y0 + 10
    parts.append(part('fabric', 'box', (0, fy0 + PANEL_D / 2, SIZE / 2 - PANEL / 2), (PANEL, PANEL_D, PANEL), 'fabric'))
    parts.append(part('lacing', 'box', (0, fy0 + PANEL_D / 2 - 15, 0), (SIZE, 12, SIZE), 'cord'))
    py = Y0 + FRAME_D + 15
    parts.append(part('plate', 'box', (0, py + PLATE_D / 2, SIZE / 2 - PLATE_H / 2), (PLATE_W, PLATE_D, PLATE_H), 'plate', faces={'edge': 'wood'}))
    for i, (sx, sz) in enumerate(((-1, -1), (1, -1), (1, 1), (-1, 1))):
        m = screw(i, sx * (PLATE_W / 2 - 22), SIZE / 2 + sz * (PLATE_H / 2 - 22))
        at, size, entry = m.attach(f'screw-{i + 1}')
        parts.append(part(f'screw-{i + 1}', 'box', at, size, 'screw'))
        meshes.append(entry)
    return {
        'v': 1, 'id': 'wilson-acoustic-panel-octagon', 'name': "Wilson's octagonal acoustic panel", 'kind': 'acoustic-panel',
        'size': [SIZE, round(D, 2), SIZE], 'basis': 'estimated',
        'sources': [
            {'what': 'construction', 'seen': SEEN, 'note': 'From his room photo (private): dark grey octagon frame, black fabric panel with rounded corners laced into it with cord, stained wooden centre plate with four screws. Two on the wall above the desk.'},
            {'what': 'estimates', 'seen': SEEN, 'note': 'All sizes estimated from the photo against the 30 in desk: 960 mm frame, 200 mm corner cuts, 65 x 40 mm bars, 720 mm panel 50 mm thick, 3 mm cord (thin enough to draw as a strand, without an outline), 160 x 235 mm plate. Lacing count and spacing estimated.'},
        ],
        'palette': {'frame': 'grey.5', 'fabric': 'grey.1', 'cord': 'grey.11', 'plate': 'brown.2', 'screw': 'grey.9'},
        'tags': ['acoustic panel', 'handmade', 'wall', 'fine detail'],
        'snaps': [{'id': 'wall', 'kind': 'wall', 'at': [0, round(Y0, 2), 0]}],
        'parts': parts,
        'x-pixel-profiles': [
            {'part': 'fabric', 'bevel': .12, 'outline': rounded_square(PANEL, PANEL_R)},
            {'part': 'plate', 'bevel': .2, 'outline': rounded_square(PLATE_W, 18, 4, PLATE_H)},
        ],
        'x-pixel-rods': lacing(),
        'x-pixel-meshes': meshes,
    }


if __name__ == '__main__':
    j = panel()
    save_shape(j)
    print(j['id'], j['size'], len(j['parts']), 'parts')
