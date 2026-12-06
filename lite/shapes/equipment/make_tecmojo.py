#!/usr/bin/env python3
"""Wilson's Tecmojo 11120102 16U open-frame rack, its 1U x 14 in vented
shelf and the 10-32 rack screw, built to docs/MODELING-STANDARD.md (the
benchmark assembly).

References (read 2026-12-05):
  - Product page and its seven photos (front three-quarter, specification
    sheet, loaded rack, front with call-outs, rear with keyholes, parts
    laid out): https://tecmojo.com/products/16u-open-frame-network-rack-19-inch-server-rack
  - Assembly manual (parts and hardware list): see SOURCES.
What the photos show and the model follows:
  - Four square steel uprights. The front ones carry one column of tapped
    round holes, numbered by unit, shared by the frame panels and the gear.
  - Flat 1U frame panels across the top and bottom of the front and back,
    screwed to the uprights through those same holes. The front top panel
    has two rows of slot vents and the MOJO mark, the bottom one row. The
    back panels carry wall-mount keyholes 16 in (406.4 mm) apart.
  - A top cover dropped inside the frame on the side rails' flanges, so
    the top reads as a recessed tray, with two cable grommets at the back.
  - Side rails top and bottom joining front and rear uprights.
  - Shelves: one bent sheet, a perforated floor turning up into side walls
    with four triangular cut-outs, a small ear with one screw at each front
    corner, back supports to the rear uprights and two shelf stops.
Estimated (the references give no number): upright section 35 x 30 mm,
sheet thickness 1.5 mm, slot and cut-out sizes, panel screw positions
(the first and last hole of the panel's unit), shelf ear height and its
screw in the middle hole, the shape of the back supports, and the
leveling feet (left out: retracted into the uprights).

Run: python3 lite/shapes/equipment/make_tecmojo.py
"""
import json
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_equipment import FACES, LIB, Panel, rgb  # noqa: E402
from meshes import Mesh  # noqa: E402

SEEN = '2026-12-05'
U = 44.45
HOLES = (6.35, 22.225, 38.1)
HOLE_X = 465.1 / 2          # rail hole centres either side of the middle
RAILS_Z = 0.4               # bottom of U1 above the rack's bottom
PAGE = 'https://tecmojo.com/products/16u-open-frame-network-rack-19-inch-server-rack'
MANUAL = 'https://cdn.shopify.com/s/files/1/0923/0001/7947/files/AV_-_-11120101_11120102_11120103.pdf?v=1759800997'
CLEAR = (0, 0, 0, 0)

# The frame, in the rack's own frame: x across, y toward the front, z up.
# Spec sheet: 519.9 x 511.8 x 712 mm overall, frame panels included.
W, D, H = 519.9, 511.8 - 2 * 2.4, 712.0
UP_W, UP_D = 35.0, 30.0     # upright: across x, deep y
SHEET = 1.5
FRONT = D / 2 - SHEET       # front uprights' front face: the mounting plane
REAR = -FRONT               # rear uprights' back face
INNER = 225.0               # uprights' inner faces: a 450 mm opening


def hole_z(unit, k):
    return RAILS_Z + (unit - 1) * U + HOLES[k]


def save_shape(j):
    with open(os.path.join(LIB, j['id'] + '.json'), 'w') as f:
        json.dump(j, f, indent=1, ensure_ascii=False)
        f.write('\n')


def part(id, shape, at, size, color, **kw):
    p = {'id': id, 'shape': shape, 'at': [round(v, 2) for v in at], 'size': [round(v, 2) for v in size], 'color': color}
    p.update(kw)
    return p


def upright_face(name, hole_from_left, numbers_left):
    """A face of an upright, 35 x 712 mm, top-left origin: its column of
    tapped holes with the unit numbers printed beside them."""
    p = Panel(name, UP_W, H, rgb('grey', 1))
    for u in range(1, 17):
        for k in range(3):
            y = H - hole_z(u, k)
            p.disc(hole_from_left, y, 3, rgb('grey', 0))       # the hole
            p.ring(hole_from_left, y, 3, 1, rgb('grey', 3))    # its tapped rim
        if 1 < u < 16:
            label = str(u)
            x = 2 if numbers_left else UP_W - 2 - p.text_w(label)
            p.text(x, int(H - hole_z(u, 1)) - 2, label, rgb('grey', 6))
    p.rect(0, 0, 1, H, rgb('grey', 2))
    p.rect(UP_W - 1, 0, 1, H, rgb('grey', 0))
    return p.save()


def side_face(name, width):
    p = Panel(name, width, H, rgb('grey', 1))
    for u in range(1, 17):
        for k in range(3):
            p.disc(width / 2, H - hole_z(u, k), 2, rgb('grey', 0))
    return p.save()


def frame_panel(name, rows, logo, keyholes):
    """A 1U frame panel, 520 x 44.45 mm: slot vents cut through (clear),
    the mark, and keyholes on the back ones. Screw holes stay solid: the
    screw heads are solid parts in front of them."""
    p = Panel(name, W, U, rgb('grey', 1))
    p.rect(0, 0, W, 1, rgb('grey', 3))
    p.rect(0, U - 1, W, 1, rgb('grey', 0))
    ys = [12, 26] if rows == 2 else [19]
    for y in ys:
        for i in range(19):
            x = 62 + i * 21
            if logo and 215 < x < 305:
                continue
            p.d.rounded_rectangle([x, y, x + 15, y + 5], radius=2, fill=CLEAR)
    if logo:
        p.text(236, 8, 'TEC', rgb('grey', 9))
        p.text(232, 16, 'MOJO', rgb('grey', 11), 3)
    if keyholes:
        for x in (W / 2 - 203.2, W / 2 + 203.2):
            p.disc(x, 16, 5, CLEAR)
            p.rect(x - 2, 16, 5, 14, CLEAR)
    return p.save()


def cover_top():
    w, d = 2 * INNER, 2 * (FRONT - UP_D)
    p = Panel('tecmojo-11120102-cover', w, d, rgb('grey', 1))
    for x in (40, w - 40):
        p.disc(x, d - 40, 26, rgb('grey', 2))     # grommet ring
        p.disc(x, d - 40, 21, rgb('grey', 0))     # brush opening
        for a in range(0, 360, 30):
            r = math.radians(a)
            p.d.line([(x, d - 40), (x + 20 * math.cos(r), d - 40 + 20 * math.sin(r))], fill=rgb('grey', 1))
    return p.save()


def rack():
    up_x = INNER + UP_W / 2
    up_y = FRONT - UP_D / 2
    parts = []
    left_hole = HOLE_X - INNER                     # 7.55 mm in from the inner edge
    face_l = upright_face('tecmojo-11120102-upright-left', UP_W - left_hole, True)
    face_r = upright_face('tecmojo-11120102-upright-right', left_hole, False)
    side = side_face('tecmojo-11120102-upright-side', UP_D)
    for sx, name in ((-1, 'left'), (1, 'right')):
        # As you face the front, the left upright's hole is near its right edge.
        parts.append(part(f'front-{name}-upright', 'box', (sx * up_x, up_y, 0), (UP_W, UP_D, H), 'steel',
                          faces={'front': face_l if sx < 0 else face_r, 'left' if sx < 0 else 'right': side}))
        parts.append(part(f'rear-{name}-upright', 'box', (sx * up_x, -up_y, 0), (UP_W, UP_D, H), 'steel',
                          faces={'back': face_r if sx < 0 else face_l, 'left' if sx < 0 else 'right': side}))
        # Side rails: an angle top and bottom, its flange turned in.
        span = 2 * (FRONT - UP_D)
        for z0, tag in ((0, 'bottom'), (H - 30, 'top')):
            parts.append(part(f'{tag}-{name}-rail', 'box', (sx * (INNER + UP_W - SHEET * 2), 0, z0), (SHEET * 2, span, 30), 'steel'))
            # The top flange reaches in under the cover's edge and carries it.
            fz = z0 if tag == 'bottom' else H - 14 - SHEET
            parts.append(part(f'{tag}-{name}-flange', 'box', (sx * (INNER - 10 + (UP_W + 10 - SHEET * 2) / 2), 0, fz), (UP_W + 10 - SHEET * 2, span, SHEET), 'steel'))
    # Frame panels across the uprights, on the mounting faces.
    header = frame_panel('tecmojo-11120102-header', 2, True, False)
    lower = frame_panel('tecmojo-11120102-lower', 1, False, False)
    rear_top = frame_panel('tecmojo-11120102-rear-top', 1, False, True)
    rear_low = frame_panel('tecmojo-11120102-rear-low', 1, False, True)
    for (id, y, unit, face, art) in (('top-front-panel', FRONT + SHEET / 2, 16, 'front', header),
                                     ('bottom-front-panel', FRONT + SHEET / 2, 1, 'front', lower),
                                     ('top-rear-panel', REAR - SHEET / 2, 16, 'back', rear_top),
                                     ('bottom-rear-panel', REAR - SHEET / 2, 1, 'back', rear_low)):
        parts.append(part(id, 'panel', (0, y, RAILS_Z + (unit - 1) * U), (W, SHEET, U), 'steel', faces={face: art}))
    # The top cover dropped onto the top flanges: a recessed tray.
    cover_z = H - 14
    parts.append(part('top-cover', 'box', (0, 0, cover_z), (2 * INNER, 2 * (FRONT - UP_D), SHEET), 'cover',
                      faces={'top': cover_top()}))
    # Screw heads: through each frame panel into the first and last hole
    # of its unit, on both uprights (front and back).
    screws = Mesh()
    for unit in (1, 16):
        for k in (0, 2):
            for sx in (-1, 1):
                z = hole_z(unit, k)
                screws.prism_y(sx * HOLE_X, z, 4.6, FRONT + SHEET, FRONT + SHEET + 2.4, 8, 3.6)
                screws.prism_y(sx * HOLE_X, z, 3.6, REAR - SHEET - 2.4, REAR - SHEET, 8, 4.6)
    at, size, mesh = screws.attach('frame-screws')
    parts.append(part('frame-screws', 'box', at, size, 'screw'))
    j = {
        'v': 1, 'id': 'tecmojo-11120102-16u', 'name': 'Tecmojo 11120102 · 16U open frame', 'kind': 'rack',
        'size': [W, D + 2 * 2.4, H], 'basis': 'spec', 'maker': 'Tecmojo', 'model': '11120102 (16U)',
        'sources': [
            {'url': PAGE, 'what': 'outer size 20.47 x 20.15 x 28.03 in (520 x 512 x 712 mm), cold-rolled steel, EIA/ECA-310-E, tapped and numbered holes, top cover with two grommets, wall keyholes 16 in apart; seven product photos', 'seen': SEEN},
            {'url': MANUAL, 'what': 'parts: top cover, top and bottom front beams, two rear beams, two side frames, two shelves, four back supports; 10-32 screws', 'seen': SEEN},
            {'what': 'construction', 'seen': SEEN, 'note': 'Estimated where the references give no number: upright section 35 x 30 mm, 1.5 mm sheet, vent slot and keyhole sizes, panel screws in the first and last hole of the unit. Leveling feet left out (retracted).'},
        ],
        'palette': {'steel': 'grey.1', 'cover': 'grey.2', 'screw': 'grey.6'},
        'tags': ['16u', 'open-frame', '19-inch', 'network rack', 'fine detail', 'perforated'],
        'snaps': [
            {'id': 'rails', 'kind': 'rack', 'at': [0, FRONT, RAILS_Z]},
            {'id': 'rear-rails', 'kind': 'rack', 'at': [0, REAR + UP_D, RAILS_Z]},
            {'id': 'top', 'kind': 'surface', 'at': [0, 0, cover_z + SHEET], 'size': [2 * INNER, 2 * (FRONT - UP_D)]},
        ],
        'parts': parts,
        'x-pixel-meshes': [mesh],
    }
    save_shape(j)


def shelf_floor(w, d):
    p = Panel('tecmojo-11120102-shelf-floor', w, d, rgb('grey', 1))
    # Staggered slots along the depth, as in the photos.
    row = 0
    for y in range(18, int(d) - 30, 26):
        off = 0 if row % 2 == 0 else 13
        for x in range(22 + off, int(w) - 26, 26):
            p.d.rounded_rectangle([x, y, x + 4, y + 18], radius=2, fill=CLEAR)
        row += 1
    return p.save()


def shelf_wall(name, d, h):
    p = Panel(name, d, h, rgb('grey', 1))
    for i in range(4):
        x0 = 40 + i * (d - 80) / 4
        tw = (d - 80) / 4 - 22
        if i % 2 == 0:
            tri = [(x0, h - 8), (x0 + tw, h - 8), (x0 + tw / 2, 10)]
        else:
            tri = [(x0, 10), (x0 + tw, 10), (x0 + tw / 2, h - 8)]
        p.d.polygon(tri, fill=CLEAR)
    return p.save()


def shelf():
    E = 238.75                       # the ears' back face: the mounting plane
    depth = 355.6                    # 14 in
    wall_x, wall_h, ear_h = 220.0, 40.0, 40.0
    floor_z = 0.0
    back = E - depth
    support_end = E - (FRONT - (REAR + UP_D))   # rear uprights' front faces
    parts = []
    inner_w = 2 * (wall_x - SHEET)
    parts.append(part('floor', 'panel', (0, (E + back) / 2, floor_z), (inner_w, depth, SHEET), 'steel',
                      faces={'top': shelf_floor(inner_w, depth), 'bottom': 'panel:tecmojo-11120102-shelf-floor'}))
    wall = shelf_wall('tecmojo-11120102-shelf-wall', depth, wall_h)
    for sx, name in ((-1, 'left'), (1, 'right')):
        parts.append(part(f'{name}-wall', 'panel', (sx * (wall_x - SHEET / 2), (E + back) / 2, 0), (SHEET, depth, wall_h), 'steel',
                          faces={name: wall, 'left' if name == 'right' else 'right': wall}))
        # The inside bend where the floor turns up into the wall.
        parts.append(part(f'{name}-bend', 'rbox', (sx * (wall_x - SHEET - 2), (E + back) / 2, 0), (4, depth, 4), 'bend', r=2))
        # Ear: bent out from the wall's front edge, flat on the mounting face.
        ear = Panel(f'tecmojo-11120102-shelf-ear-{name}', 241.3 - wall_x, ear_h, rgb('grey', 1))
        hx = (HOLE_X - wall_x) if sx > 0 else (241.3 - HOLE_X)
        ear.disc(hx, ear_h - HOLES[1], 3, rgb('grey', 0))
        parts.append(part(f'{name}-ear', 'box', (sx * (wall_x + (241.3 - wall_x) / 2), E + SHEET / 2, 0), (241.3 - wall_x, SHEET, ear_h), 'steel',
                          faces={'front': ear.save()}))
        # Back support: a bar bolted to the wall's rear end, out to the rear
        # upright, with a tab against its front face.
        parts.append(part(f'{name}-support', 'box', (sx * (wall_x + 1.5), (back + 60 + support_end) / 2, 8), (3, back + 60 - support_end, 24), 'steel'))
        parts.append(part(f'{name}-support-tab', 'box', (sx * (wall_x + 3 + 8), support_end + SHEET, 8), (16, 3, 24), 'steel'))
    parts.append(part('rear-lip', 'box', (0, back + SHEET / 2, 0), (inner_w, SHEET, 15), 'steel'))
    for sx in (-1, 1):
        parts.append(part(f'stop-{"l" if sx < 0 else "r"}', 'box', (sx * 110, back + 60, SHEET), (6, 6, 22), 'stop'))
    d = E + SHEET - support_end
    j = {
        'v': 1, 'id': 'tecmojo-11120102-shelf', 'name': 'Tecmojo vented rack shelf · 1U x 14 in', 'kind': 'rack-shelf',
        'size': [482.6, round(d, 2), U], 'basis': 'spec', 'maker': 'Tecmojo', 'model': '1U 14 in shelf (with 11120102)',
        'sources': [
            {'url': PAGE, 'what': 'includes two 1U 14 in vented shelves, four shelf back supports, four shelf stops; photos of the shelf alone and installed', 'seen': SEEN},
            {'what': 'construction', 'seen': SEEN, 'note': 'Estimated: 1.5 mm sheet, wall height 40 mm, slot and cut-out sizes, ear screw in the middle hole of the unit, back supports drawn straight to the rear uprights (the photos show them angled).'},
        ],
        'palette': {'steel': 'grey.1', 'bend': 'grey.2', 'stop': 'grey.0'},
        'tags': ['1u', 'rack shelf', '19-inch', 'vented shelf', 'perforated', 'fine detail'],
        'snaps': [
            {'id': 'rack-ears', 'kind': 'rack', 'at': [0, E, 0]},
            {'id': 'tray', 'kind': 'surface', 'at': [0, (E + back) / 2, SHEET], 'size': [inner_w - 8, depth - 4]},
        ],
        'x-rack': {'screws': [[-HOLE_X, HOLES[1]], [HOLE_X, HOLES[1]]]},
        'parts': parts,
    }
    # Shift so the shape is centred front to back, as every shape is.
    mid = (E + SHEET + support_end) / 2
    for p in j['parts']:
        p['at'][1] = round(p['at'][1] - mid, 2)
    for s in j['snaps']:
        s['at'][1] = round(s['at'][1] - mid, 2)
    save_shape(j)


def screw():
    """A 10-32 pan-head rack screw, as it sits in a rail hole: only the head
    shows, 9.5 mm across and 2.6 mm proud, with its cross."""
    m = Mesh()
    m.prism_y(0, 4.75, 4.75, 0, 1.8, 12, 4.4)
    m.prism_y(0, 4.75, 4.3, 1.8, 2.6, 12, 3.2)
    at, size, mesh = m.attach('head')
    j = {
        'v': 1, 'id': 'rack-screw-10-32', 'name': 'Rack screw · 10-32 pan head', 'kind': 'screw',
        'size': [round(v, 2) for v in size], 'basis': 'spec', 'maker': 'generic', 'model': '10-32 x 5/8 in pan head',
        'sources': [{'url': MANUAL, 'what': '10-32 rack screws supplied with the rack', 'seen': SEEN}],
        'palette': {'steel': 'grey.6'},
        'tags': ['screw', 'hardware'],
        'parts': [part('head', 'box', at, size, 'steel')],
        'x-pixel-meshes': [mesh],
    }
    for p in j['parts']:
        p['at'][1] = 0
    save_shape(j)


if __name__ == '__main__':
    for old in ('tecmojo-16u-upright', 'tecmojo-16u-header', 'tecmojo-16u-lower', 'tecmojo-16u-cover', 'tecmojo-16u-shelf-tray', 'tecmojo-16u-shelf-ear'):
        f = os.path.join(FACES, old + '.png')
        if os.path.exists(f):
            os.remove(f)
    rack()
    shelf()
    screw()
