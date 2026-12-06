"""Closed triangle meshes for x-pixel-meshes: round things that face
forward (knobs, screw heads, buttons), which a vertical cylinder part
can't be. Points are in the shape's mm; `attach` turns them into
fractions of the part box they belong to (x across, y back to front,
z bottom to top), the form the shape file stores."""
import math


class Mesh:
    def __init__(self):
        self.v, self.t = [], []

    def prism_y(self, cx, cz, r, y0, y1, sides=12, r1=None):
        """A round prism along y (back y0 to front y1), radius r at the back
        and r1 (default r) at the front: a knob, a screw head, a jack nut."""
        r1 = r if r1 is None else r1
        n = len(self.v)
        for i in range(sides):
            a = 2 * math.pi * (i + .5) / sides
            self.v.append((cx + r * math.cos(a), y0, cz + r * math.sin(a)))
        for i in range(sides):
            a = 2 * math.pi * (i + .5) / sides
            self.v.append((cx + r1 * math.cos(a), y1, cz + r1 * math.sin(a)))
        for i in range(sides):
            j = (i + 1) % sides
            self.t += [(n + i, n + j, n + sides + j), (n + i, n + sides + j, n + sides + i)]
        for i in range(1, sides - 1):
            self.t.append((n, n + i + 1, n + i))                       # back cap
            self.t.append((n + sides, n + sides + i, n + sides + i + 1))  # front cap

    def box(self, x0, y0, z0, x1, y1, z1):
        n = len(self.v)
        for z in (z0, z1):
            for (x, y) in ((x0, y0), (x1, y0), (x1, y1), (x0, y1)):
                self.v.append((x, y, z))
        q = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
        for a, b, c, d in q:
            self.t += [(n + a, n + b, n + c), (n + a, n + c, n + d)]

    def bounds(self, pad=0.0):
        xs, ys, zs = zip(*self.v)
        return (min(xs) - pad, min(ys) - pad, min(zs) - pad, max(xs) + pad, max(ys) + pad, max(zs) + pad)

    def attach(self, part_id):
        """The part box (at, size) that holds the mesh, and the
        x-pixel-meshes entry for it."""
        x0, y0, z0, x1, y1, z1 = self.bounds()
        w, d, h = x1 - x0, y1 - y0, z1 - z0
        at = ((x0 + x1) / 2, (y0 + y1) / 2, z0)
        verts = [[round((x - x0) / w, 6), round((y - y0) / d, 6), round((z - z0) / h, 6)] for (x, y, z) in self.v]
        assert len(verts) <= 256 and len(self.t) <= 512, (part_id, len(verts), len(self.t))
        assert len({tuple(p) for p in verts}) == len(verts), part_id
        return at, (w, d, h), {'part': part_id, 'vertices': verts, 'triangles': [list(t) for t in self.t]}
