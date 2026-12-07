#!/usr/bin/env python3
"""Wilson's own corner desk and its modular pieces, plus the GeeekPi 9 in
rack monitor that insets into the desk riser's diagonal face.

Wilson built the desk himself, so there is no maker drawing. The numbers
come from what he told us (2026-12-07) and from two of his photos (kept
private, not in this public repository): the stained desk in his room, and
the unfinished desk with all its pieces in his workshop.
  - From Wilson: the long run is about 92 in (2337 mm), the return
    "40 something" in (1118 mm = 44 in, estimated), 23 in (584 mm) deep.
    Both end boxes are the same Tecmojo rack enclosure, sized so the
    Tecmojo 11120102 16U rack fits exactly. The diagonal face of the
    corner riser is a wooden panel; he wants to inset his GeeekPi 9 in
    rack monitor into it.
  - From the photos: a two-inch pine plank top in two runs with a 45 degree
    chamfer at the inside corner, dark stained, a cable grommet in the far
    back corner, plywood slab legs, a plywood apron under the front edge
    and 2x4 stretchers along both walls. The corner riser has an open
    cubby on the left, the diagonal face, and a closed section over the
    corner. Each enclosure is a plywood box with a pine plank lid at the
    front, a raised plywood box at the back, and round cable holes.
Everything else is estimated and says so in the shape's sources.

Run: python3 lite/shapes/equipment/make_desk.py
"""
import json
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_equipment import LIB  # noqa: E402
from meshes import Mesh  # noqa: E402

SEEN = '2026-12-07'
PLY = 19.0          # 3/4 in plywood
PLANK = 38.0        # 2x pine, 1.5 in
TECMOJO = (519.9, 511.8, 712.0)   # tecmojo-11120102-16u outer size
GEEEKPI = 'https://wiki.deskpi.com/rackmate/accessories/dp-0100-9-inch-touch-lcd/'

# The GeeekPi DP-0100's front plate and the body behind it (wiki, read
# 2026-12-07): 250 x 132 plate, display area 219 x 111, 34.5 mm overall.
MON_W, MON_H, MON_D, MON_PLATE = 250.0, 132.0, 34.5, 2.4
MON_BODY_W, MON_BODY_H = 219.0, 111.0
# The opening the body passes through: the body plus 2.5 mm a side.
HOLE_W, HOLE_H = MON_BODY_W + 5, MON_BODY_H + 4


def r2(v):
    return round(v, 2)


def part(id, shape, at, size, color, **kw):
    p = {'id': id, 'shape': shape, 'at': [r2(v) for v in at], 'size': [r2(v) for v in size], 'color': color}
    p.update(kw)
    return p


def box_part(id, x0, y0, z0, x1, y1, z1, color, **kw):
    """A box part from its corners, in the shape's frame."""
    return part(id, 'box', ((x0 + x1) / 2, (y0 + y1) / 2, z0), (x1 - x0, y1 - y0, z1 - z0), color, **kw)


def save_shape(j):
    with open(os.path.join(LIB, j['id'] + '.json'), 'w') as f:
        json.dump(j, f, indent=1, ensure_ascii=False)
        f.write('\n')


def prism_z(m, poly, z0, z1):
    """A closed prism standing on a convex plan polygon (x, y points
    counter-clockwise seen from above)."""
    n = len(m.v)
    k = len(poly)
    for (x, y) in poly:
        m.v.append((x, y, z0))
    for (x, y) in poly:
        m.v.append((x, y, z1))
    tris = []
    for i in range(1, k - 1):
        tris.append((n, n + i + 1, n + i))              # bottom
        tris.append((n + k, n + k + i, n + k + i + 1))  # top
    for i in range(k):
        j = (i + 1) % k
        tris += [(n + i, n + j, n + k + j), (n + i, n + k + j, n + k + i)]
    orient(m, n, tris)


def holed_panel(m, w, h, t, cu, cz, r, to_world, sides=16, rz=None):
    """A flat board w x h, t thick, with a round hole of radius r at
    (cu, cz) through it: a cable hole. The board is built in (u across,
    s through, z up) with u 0..w, s 0..t, z 0..h; to_world maps those to
    the shape's x, y, z. The ring between the board edge and the hole is
    fanned from each hole point to the board corner of its quadrant. With
    sides=4 and r, rz set to half the opening times sqrt 2, the hole is a
    rectangle: a cut-out for an inset display."""
    rz = r if rz is None else rz
    assert sides % 4 == 0
    corners = [(w, h), (0, h), (0, 0), (w, 0)]      # one per quadrant, counter-clockwise
    hole = [(cu + r * math.cos(2 * math.pi * (i + .5) / sides), cz + rz * math.sin(2 * math.pi * (i + .5) / sides)) for i in range(sides)]
    ring = corners + hole
    n = len(m.v)
    for s in (0.0, t):
        for (u, z) in ring:
            m.v.append(to_world(u, s, z))
    k = len(ring)
    q = sides // 4
    face = []                                       # counter-clockwise in (u, z)
    for c in range(4):
        for i in range(c * q, c * q + q - 1):
            face.append((c, 4 + i + 1, 4 + i))
        last, first = 4 + c * q + q - 1, 4 + (c * q + q) % sides
        face += [(c, (c + 1) % 4, first), (c, first, last)]
    tris = []
    for (a, b, c) in face:
        tris.append((n + a, n + b, n + c))
        tris.append((n + k + a, n + k + c, n + k + b))
    for c in range(4):
        a, b = c, (c + 1) % 4
        tris += [(n + b, n + a, n + k + a), (n + b, n + k + a, n + k + b)]
    for i in range(sides):
        a, b = 4 + i, 4 + (i + 1) % sides
        tris += [(n + a, n + b, n + k + b), (n + a, n + k + b, n + k + a)]
    orient(m, n, tris)


def orient(m, n, tris):
    """Add tris, turned so they face outward (positive volume)."""
    vol = 0.0
    for (a, b, c) in tris:
        (ax, ay, az), (bx, by, bz), (cx, cy, cz) = m.v[a], m.v[b], m.v[c]
        vol += ax * (by * cz - bz * cy) - ay * (bx * cz - bz * cx) + az * (bx * cy - by * cx)
    if vol < 0:
        tris = [(a, c, b) for (a, b, c) in tris]
    m.t += tris


def check_closed(m, name):
    edges = {}
    for (a, b, c) in m.t:
        for e in ((a, b), (b, c), (c, a)):
            edges[e] = edges.get(e, 0) + 1
    bad = [e for e, k in edges.items() if k != 1 or edges.get((e[1], e[0])) != 1]
    assert not bad, (name, bad[:5])


def mesh_part(m, id, color, meshes, parts, **kw):
    """A mesh part. Its surfaces are 'edge' faces, so it is grained like
    the boxes beside it unless told otherwise."""
    kw.setdefault('faces', {'edge': 'wood'})
    check_closed(m, id)
    at, size, entry = m.attach(id)
    parts.append(part(id, 'box', at, size, color, **kw))
    meshes.append(entry)


# --- The desk -------------------------------------------------------------
# Frame: x across facing the desk from the room, y back (wall) to front,
# z up, origin at the centre of the footprint, as every shape. The long
# run is along the back wall, the return along the right wall: the
# corner-desk convention.
W, D, H = 2337.0, 1118.0, 762.0     # 92 in, 44 in (estimated), 30 in (estimated)
DEPTH = 584.0                       # 23 in
X0, X1, Y0, Y1 = -W / 2, W / 2, -D / 2, D / 2
FRONT = Y0 + DEPTH                  # main run's front edge
INSIDE = X1 - DEPTH                 # return's inner edge
CHAMFER = 305.0                     # the 45 degree cut at the inside corner, estimated
TOP_Z = H - PLANK
STAIN, PINE, PLYWOOD = 'stain', 'pine', 'ply'
PALETTE = {STAIN: 'brown.2', PINE: 'brown.7', PLYWOOD: 'brown.8', 'grommet': 'grey.1'}


def desk():
    parts, meshes = [], []
    wood = {'top': 'wood', 'front': 'wood'}
    parts.append(box_part('top', X0, Y0, TOP_Z, X1, FRONT, H, STAIN, faces=wood))
    parts.append(box_part('return-top', INSIDE, FRONT, TOP_Z, X1, Y1, H, STAIN, faces={'top': 'wood', 'left': 'wood', 'front': 'wood'}))
    m = Mesh()
    prism_z(m, [(INSIDE - CHAMFER, FRONT), (INSIDE, FRONT), (INSIDE, FRONT + CHAMFER)], TOP_Z, H)
    mesh_part(m, 'corner-chamfer', STAIN, meshes, parts)
    leg_h = TOP_Z
    inset = 40.0
    # Slab legs: plywood on edge, front to back at the left end, across
    # the return at its end, and along the return's inner edge.
    parts.append(box_part('leg-left', X0 + inset, Y0 + inset, 0, X0 + inset + PLY, FRONT - inset, leg_h, PLYWOOD, faces={'left': 'wood', 'right': 'wood'}))
    parts.append(box_part('leg-return-end', INSIDE + inset, Y1 - inset - PLY, 0, X1 - inset, Y1 - inset, leg_h, PLYWOOD, faces={'front': 'wood'}))
    parts.append(box_part('leg-return-inner', INSIDE + inset, FRONT + CHAMFER, 0, INSIDE + inset + PLY, Y1 - inset - PLY, leg_h, PLYWOOD, faces={'left': 'wood'}))
    # A plywood apron under the main run's front edge, set back, from the
    # left leg to the chamfer.
    apron_h = 180.0
    parts.append(box_part('apron', X0 + inset + PLY, FRONT - 60 - PLY, TOP_Z - apron_h, INSIDE - CHAMFER, FRONT - 60, TOP_Z, PINE, faces={'front': 'wood'}))
    # 2x4 stretchers (38 x 89) low along both walls.
    sz = 150.0
    parts.append(box_part('stretcher-back', X0 + inset + PLY, Y0 + inset, sz, X1 - inset, Y0 + inset + 38, sz + 89, PINE, faces={'front': 'wood'}))
    parts.append(box_part('stretcher-right', X1 - inset - 38, Y0 + inset + 38, sz, X1 - inset, Y1 - inset - PLY, sz + 89, PINE, faces={'left': 'wood'}))
    parts.append(part('grommet', 'cylinder', (X1 - 150, Y0 + 150, H - 1), (60, 60, 3), 'grommet', sides=12))
    return {
        'v': 1, 'id': 'wilson-corner-desk', 'name': "Wilson's corner desk", 'kind': 'corner-desk',
        'size': [W, D, H + 2], 'basis': 'estimated',
        'sources': [
            {'what': 'dimensions', 'seen': SEEN, 'note': 'From Wilson: long run about 92 in, return "40 something" in, 23 in deep. The return is estimated at 44 in (1118 mm) and the height at 30 in (762 mm).'},
            {'what': 'construction', 'seen': SEEN, 'note': 'From two of his photos (private): 2x pine plank top in two runs, dark stain, 45 degree chamfer at the inside corner, a grommet with a 2 mm lip in the far back corner, plywood slab legs, a plywood apron, 2x4 stretchers along both walls.'},
            {'what': 'estimates', 'seen': SEEN, 'note': 'Estimated: chamfer 12 in (305 mm), leg and apron positions, apron 180 mm tall, stretchers 150 mm up.'},
        ],
        'palette': PALETTE,
        'tags': ['corner desk', 'handmade', 'pine', 'plywood', 'fine detail'],
        'snaps': [
            {'id': 'top', 'kind': 'surface', 'at': [0, r2((Y0 + FRONT) / 2), H], 'size': [W, DEPTH]},
            {'id': 'return', 'kind': 'surface', 'at': [r2((INSIDE + X1) / 2), r2((FRONT + Y1) / 2), H], 'size': [DEPTH, r2(Y1 - FRONT)]},
        ],
        'parts': parts,
        'x-pixel-meshes': meshes,
    }


# --- The corner riser -------------------------------------------------------
# It stands on the desk top in the corner. Planned in desk coordinates,
# then shifted so its own footprint is centred.
R_H = 180.0                          # estimated
R_LEFT = -32.0                       # left end, estimated
R_CUBBY = Y0 + 260.0                 # the cubby section's front, estimated
R_DEEP = Y0 + 480.0                  # the corner section's front, estimated
DIAG = 220.0                         # diagonal run in x and in y, estimated


def riser():
    parts, meshes = [], []
    dx0 = 568.0                      # where the diagonal starts (desk x), estimated
    p0 = (dx0, R_CUBBY)
    p1 = (dx0 + DIAG, R_DEEP)
    cx, cy = (R_LEFT + X1) / 2, (Y0 + R_DEEP) / 2

    def L(x, y):                     # desk plan -> riser frame
        return (x - cx, y - cy)

    top_z = R_H - PLY
    a, b = L(R_LEFT, Y0), L(dx0, R_CUBBY)
    parts.append(box_part('top-left', a[0], a[1], top_z, b[0], b[1], R_H, PLYWOOD, faces={'top': 'wood', 'front': 'wood'}))
    m = Mesh()
    prism_z(m, [L(dx0, Y0), L(X1, Y0), L(X1, R_DEEP), L(*p1), L(*p0)], top_z, R_H)
    mesh_part(m, 'top-corner', PLYWOOD, meshes, parts)
    a, b = L(R_LEFT, Y0), L(X1, Y0 + PLY)
    parts.append(box_part('back', a[0], a[1], 0, b[0], b[1], top_z, PLYWOOD))
    a, b = L(R_LEFT, Y0 + PLY), L(R_LEFT + PLY, R_CUBBY)
    parts.append(box_part('side-left', a[0], a[1], 0, b[0], b[1], top_z, PLYWOOD, faces={'left': 'wood', 'front': 'wood'}))
    a, b = L(dx0 - PLY, Y0 + PLY), L(dx0, R_CUBBY)
    parts.append(box_part('divider', a[0], a[1], 0, b[0], b[1], top_z, PLYWOOD, faces={'left': 'wood'}))
    a, b = L(X1 - PLY, Y0 + PLY), L(X1, R_DEEP)
    parts.append(box_part('side-right', a[0], a[1], 0, b[0], b[1], top_z, PLYWOOD, faces={'right': 'wood'}))
    a, b = L(p1[0], R_DEEP - PLY), L(X1 - PLY, R_DEEP)
    parts.append(box_part('front-right', a[0], a[1], 0, b[0], b[1], top_z, PLYWOOD, faces={'front': 'wood'}))
    # The diagonal face: a plywood board on the 45 degree line, its front on
    # the line, with the opening the GeeekPi's body passes through so its
    # front plate sits flush on the board.
    length = math.hypot(p1[0] - p0[0], p1[1] - p0[1])
    u = ((p1[0] - p0[0]) / length, (p1[1] - p0[1]) / length)
    inward = (u[1], -u[0])           # into the riser, away from the person
    q0 = L(*p0)

    def face_world(uu, s, z):
        return (q0[0] + uu * u[0] + s * inward[0], q0[1] + uu * u[1] + s * inward[1], z)

    m = Mesh()
    hole_z = top_z / 2
    holed_panel(m, length, top_z, PLY, length / 2, hole_z, HOLE_W / 2 * math.sqrt(2), face_world, sides=4, rz=HOLE_H / 2 * math.sqrt(2))
    mesh_part(m, 'diagonal-face', PLYWOOD, meshes, parts)
    mid = face_world(length / 2, 0, hole_z)
    return {
        'v': 1, 'id': 'wilson-desk-corner-riser', 'name': "Corner riser for Wilson's desk", 'kind': 'desk-riser',
        'size': [r2(X1 - R_LEFT), r2(R_DEEP - Y0), R_H], 'basis': 'estimated',
        'sources': [
            {'what': 'construction', 'seen': SEEN, 'note': 'From his workshop photo (private): plywood riser over the desk corner, open cubby on the left, a 45 degree face, a closed section over the corner. From Wilson: the diagonal face is a wooden panel to inset his GeeekPi 9 in rack monitor.'},
            {'what': 'estimates', 'seen': SEEN, 'note': 'All sizes estimated: 180 mm tall, cubby 260 mm deep, corner section 480 mm deep, diagonal 311 mm wide.'},
            {'url': GEEEKPI, 'what': f'inset opening {HOLE_W:g} x {HOLE_H:g} mm for the DP-0100 body (display area 219 x 111 mm); its 250 x 132 mm front plate covers the cut', 'seen': SEEN},
        ],
        'palette': PALETTE,
        'tags': ['desk riser', 'handmade', 'plywood', 'inset display', 'fine detail'],
        'snaps': [
            {'id': 'top', 'kind': 'surface', 'at': [r2((R_LEFT + X1) / 2 - cx), r2((Y0 + R_CUBBY) / 2 - cy), R_H], 'size': [r2(X1 - R_LEFT), r2(R_CUBBY - Y0)]},
        ],
        'x-inset': [{'id': 'diagonal-face', 'fits': 'geeekpi-dp-0100', 'at': [r2(mid[0]), r2(mid[1]), r2(hole_z)], 'rot': 45, 'opening': [HOLE_W, HOLE_H], 'depth': PLY}],
        'parts': parts,
        'x-pixel-meshes': meshes,
    }


# --- The rack enclosure (two of them, one each end) -------------------------
CLEAR = 3.0                          # clearance around the rack, estimated
E_IN_W = TECMOJO[0] + 2 * CLEAR
E_IN_D = TECMOJO[1] + 2 * CLEAR
E_IN_H = TECMOJO[2] + 2 * CLEAR
E_W = E_IN_W + 2 * PLY
E_D = E_IN_D + PLY                   # open front, plywood back
E_H = PLY + E_IN_H + PLY             # floor, rack, top
LID_D = 300.0                        # plank lid at the front, estimated
BOX_H = 150.0                        # raised box at the back, estimated
CABLE_R = 38.0                       # 3 in hole saw, estimated


def enclosure():
    parts, meshes = [], []
    yb, yf = -E_D / 2, E_D / 2

    def side(id, x0):
        m = Mesh()
        holed_panel(m, E_D, E_H, PLY, 130, 150, CABLE_R, lambda u, s, z: (x0 + s, yb + u, z))
        mesh_part(m, id, PLYWOOD, meshes, parts)

    side('side-left', -E_W / 2)
    side('side-right', E_W / 2 - PLY)
    m = Mesh()
    holed_panel(m, E_IN_W, E_IN_H, PLY, E_IN_W / 2, E_IN_H - 120, CABLE_R, lambda u, s, z: (-E_IN_W / 2 + u, yb + s, PLY + z))
    mesh_part(m, 'back', PLYWOOD, meshes, parts)
    parts.append(box_part('floor', -E_IN_W / 2, yb + PLY, 0, E_IN_W / 2, yf, PLY, PLYWOOD, faces={'front': 'wood'}))
    parts.append(box_part('top', -E_W / 2, yb, E_H - PLY, E_W / 2, yf, E_H, PLYWOOD, faces={'front': 'wood'}))
    parts.append(box_part('lid', -E_W / 2, yf - LID_D, E_H, E_W / 2, yf, E_H + PLANK, PINE, faces={'top': 'wood', 'front': 'wood', 'left': 'wood', 'right': 'wood'}))
    # The raised box behind the lid: plywood, open to the wall, a cable
    # hole through each side.
    z0 = E_H
    bd = E_D - LID_D

    def box_side(id, x0):
        m = Mesh()
        holed_panel(m, bd, BOX_H - PLY, PLY, bd / 2, (BOX_H - PLY) / 2, CABLE_R, lambda u, s, z: (x0 + s, yb + u, z0 + z))
        mesh_part(m, id, PLYWOOD, meshes, parts)

    box_side('box-left', -E_W / 2)
    box_side('box-right', E_W / 2 - PLY)
    parts.append(box_part('box-front', -E_W / 2 + PLY, yb + bd - PLY, z0, E_W / 2 - PLY, yb + bd, z0 + BOX_H - PLY, PLYWOOD, faces={'front': 'wood'}))
    parts.append(box_part('box-top', -E_W / 2, yb, z0 + BOX_H - PLY, E_W / 2, yb + bd, z0 + BOX_H, PLYWOOD, faces={'top': 'wood', 'front': 'wood'}))
    return {
        'v': 1, 'id': 'wilson-tecmojo-enclosure', 'name': 'Tecmojo rack enclosure (Wilson-built)', 'kind': 'cabinet',
        'size': [r2(E_W), r2(E_D), r2(E_H + BOX_H)], 'basis': 'estimated',
        'sources': [
            {'what': 'construction', 'seen': SEEN, 'note': 'From Wilson: both end boxes are the same enclosure, sized so the Tecmojo 11120102 16U rack fits exactly. From his workshop photo (private): plywood box, open front, pine plank lid at the front, raised plywood box at the back, round cable holes.'},
            {'what': 'estimates', 'seen': SEEN, 'note': 'Estimated: 3 mm clearance, 3/4 in plywood, plywood back, 300 mm lid, 150 mm raised box, 3 in holes and their places.'},
            {'url': 'https://tecmojo.com/products/16u-open-frame-network-rack-19-inch-server-rack', 'what': 'the rack it holds: 520 x 512 x 712 mm outer', 'seen': '2026-12-05'},
        ],
        'palette': PALETTE,
        'tags': ['rack enclosure', 'handmade', 'plywood', 'fine detail'],
        'snaps': [
            {'id': 'bay', 'kind': 'surface', 'at': [0, r2((yb + PLY + yf) / 2), PLY], 'size': [r2(E_IN_W), r2(E_IN_D)]},
            {'id': 'lid', 'kind': 'surface', 'at': [0, r2(yf - LID_D / 2), r2(E_H + PLANK)], 'size': [r2(E_W), LID_D]},
            {'id': 'box', 'kind': 'surface', 'at': [0, r2(yb + bd / 2), r2(E_H + BOX_H)], 'size': [r2(E_W), r2(bd)]},
        ],
        'parts': parts,
        'x-pixel-meshes': meshes,
    }


# --- The GeeekPi 9 in rack monitor ------------------------------------------
def geeekpi():
    body_d = MON_D - MON_PLATE
    yf = MON_D / 2
    parts = [
        box_part('body', -MON_BODY_W / 2, -yf, (MON_H - MON_BODY_H) / 2, MON_BODY_W / 2, yf - MON_PLATE, (MON_H + MON_BODY_H) / 2, 'shell'),
        part('plate', 'panel', (0, yf - MON_PLATE / 2, 0), (MON_W, MON_PLATE, MON_H), 'plate'),
        part('screen', 'panel', (0, yf + .3, (MON_H - 111.888) / 2), (198.912, .6, 111.888), 'glass', faces={'front': 'screen'}),
    ]
    return {
        'v': 1, 'id': 'geeekpi-dp-0100', 'name': 'GeeekPi DP-0100 · 9 in rack touch monitor', 'kind': 'monitor',
        'size': [MON_W, MON_D, MON_H], 'basis': 'spec', 'maker': 'GeeekPi (DeskPi)', 'model': 'DP-0100 9 in 1280x720 3U',
        'sources': [
            {'url': GEEEKPI, 'what': 'overall 249.97 x 132 x 34.5 mm, display area 219 x 111 mm, active area 198.912 x 111.888 mm, 2.4 mm plate, rear HDMI, two USB-C (5 V and touch), 3.5 mm audio, OSD buttons', 'seen': SEEN},
            {'what': 'construction', 'seen': SEEN, 'note': 'Estimated: the body behind the plate is drawn as the display area by the depth left after the plate; the screen centred on it; screws in the standard 6.35 and 127 mm holes (the wiki hole numbers disagree). Assumed this is the model Wilson owns (his words: GeekPi 9 in rack mounted monitor).'},
        ],
        'palette': {'plate': 'grey.1', 'shell': 'grey.2', 'glass': 'grey.0'},
        'tags': ['monitor', '10-inch rack', '3u', 'touch screen'],
        # The plate's back is the mounting plane. Screws in the standard
        # holes of the bottom and top units, 236.525 mm apart (the wiki's
        # 7 mm side margin puts them at 236 mm).
        'snaps': [{'id': 'rack-ears', 'kind': 'rack', 'at': [0, r2(yf - MON_PLATE), 0]}],
        'x-rack': {'screws': [[-118.26, 6.35], [118.26, 6.35], [-118.26, 127.0], [118.26, 127.0]]},
        'parts': parts,
    }


if __name__ == '__main__':
    for j in (desk(), riser(), enclosure(), geeekpi()):
        save_shape(j)
        print(j['id'], j['size'], len(j['parts']), 'parts')
