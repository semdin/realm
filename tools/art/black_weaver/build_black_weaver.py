"""Black Weaver -- Blender candidate (static rest-pose model, no rig).

Everything is authored here: geometry is lofted from the game's 48-joint
spider rest pose (rig_rest.json beside this file), textures are synthesised with numpy
from the 3D surface position of every texel and packed into the GLB.

Run headless:
    blender -b --factory-startup --python build_black_weaver.py -- --out black_weaver_blender.glb [--render <dir>]
Run in a live Blender (MCP): exec() the file with BW_ARGV = [...] in its globals;
the live run never factory-resets, it only clears the scene's objects.

Conventions
-----------
* All design maths is in glTF space: +Y up, creature faces +Z, metres, feet on
  y = 0.  Blender (x, y, z) = glTF (x, -z, y); the exporter (+Y up) undoes it.
* One mesh object per rig joint: Body, Head (+ eyes), Abdomen, Chelicera_L/R,
  Pedipalp_L/R, Leg{L,R}{1..4}_{Coxa,Femur,Patella,Tibia,Tarsus}.  Each
  object's origin sits on its joint head; a leg segment runs from its joint to
  the child joint (the Tarsus on to a foot tip on y = 0).
* Two materials: BW_Chitin (1024 atlas: albedo sRGB, normal OpenGL +Y,
  ORM = occlusion/roughness/metallic) and BW_Eyes (faint amber emissive).
* Every surface is a loft (rings of points, poles at closed ends) whose UV
  island is a rectangle in the atlas; spikes/bristles get small fan cells.
  No island overlaps another and no island is mirrored onto another.
"""
import bpy
import math
import os
import sys
import json
import struct
import time

import numpy as np
from mathutils import Vector, Matrix
from mathutils.bvhtree import BVHTree

T_START = time.time()
LIVE = not bpy.app.background
if LIVE:
    ARGV = list(globals().get("BW_ARGV", []))
else:
    ARGV = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def _arg(name, default=None):
    if name in ARGV:
        i = ARGV.index(name)
        if i + 1 < len(ARGV):
            return ARGV[i + 1]
    return default


HERE = os.path.dirname(os.path.abspath(globals().get("__file__", "build_black_weaver.py")))
OUT = os.path.abspath(_arg("--out", os.path.join(HERE, "black_weaver_blender.glb")))
RIG_PATH = os.path.abspath(_arg("--rig", os.path.join(HERE, "rig_rest.json")))
RENDER_DIR = _arg("--render")
RENDER_DIR = os.path.abspath(RENDER_DIR) if RENDER_DIR else None
RENDER_SAMPLES = int(_arg("--samples", "96"))
RENDER_RES = int(_arg("--res", "1024"))
VIEWS_ARG = _arg("--views", "front,side,top,three_quarter")
NO_EXPORT = "--no-export" in ARGV
REPORT_PATH = _arg("--report")
TEX = 1024
SEED = 7341


def log(*a):
    print("[weaver %6.1fs]" % (time.time() - T_START), *a, flush=True)


# ============================================================ rig + scene
with open(RIG_PATH, "r", encoding="utf-8") as fh:
    RIG = {k: np.array(v["head"], dtype=np.float64) for k, v in json.load(fh)["joints"].items()}

if LIVE:
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    for c in list(bpy.data.collections):
        if c.name.startswith("BlackWeaver"):
            bpy.data.collections.remove(c)
    for coll in (bpy.data.meshes, bpy.data.materials, bpy.data.images, bpy.data.lights, bpy.data.cameras):
        for d in list(coll):
            if d.users == 0:
                coll.remove(d)
else:
    bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.unit_settings.system = "METRIC"
scene.unit_settings.scale_length = 1.0


def g2b(p):
    """glTF (x, y-up, z-forward) -> Blender (x, y, z-up)."""
    return Vector((float(p[0]), float(-p[2]), float(p[1])))


# ============================================================ small maths
def nrm(v):
    v = np.asarray(v, dtype=np.float64)
    n = np.linalg.norm(v)
    return v / n if n > 1e-12 else v


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def lerp(a, b, t):
    return a + (b - a) * t


def frame(fwd, up_hint, sgn=1.0, alt_hint=None):
    """(side, up) perpendicular to fwd; side is mirrored with sgn."""
    up = up_hint - fwd * np.dot(fwd, up_hint)
    if np.linalg.norm(up) < 0.12:
        h = alt_hint if alt_hint is not None else np.array([1.0, 0.0, 0.0])
        up = h - fwd * np.dot(fwd, h)
    up = nrm(up)
    side = nrm(np.cross(up, fwd)) * sgn
    return side, up


def cr_interp(stations, z):
    """Catmull-Rom (non-uniform) interpolation of station rows (z, a, b, ...)."""
    zs = [s[0] for s in stations]
    vals = [np.array(s[1:], dtype=np.float64) for s in stations]
    if z <= zs[0]:
        return vals[0]
    if z >= zs[-1]:
        return vals[-1]
    i = max(j for j in range(len(zs) - 1) if zs[j] <= z)
    z0, z1 = zs[i], zs[i + 1]
    t = (z - z0) / (z1 - z0)

    def tang(k):
        a = max(0, k - 1)
        b = min(len(zs) - 1, k + 1)
        return (vals[b] - vals[a]) / (zs[b] - zs[a]) * (z1 - z0)

    m0, m1 = tang(i), tang(i + 1)
    t2, t3 = t * t, t * t * t
    return ((2 * t3 - 3 * t2 + 1) * vals[i] + (t3 - 2 * t2 + t) * m0
            + (-2 * t3 + 3 * t2) * vals[i + 1] + (t3 - t2) * m1)


# ============================================================ part builder
RECTS = {}          # island name -> dict (grid data for texturing, metric size)
BRISTLE_COUNT = [0]
PARTS = []


class Part:
    def __init__(self, name, origin):
        self.name = name
        self.origin = np.asarray(origin, dtype=np.float64)
        self.V = []
        self.F = []     # (vertex tuple, material index, [(island, u, v), ...])
        PARTS.append(self)

    def vert(self, p):
        self.V.append(np.asarray(p, dtype=np.float64))
        return len(self.V) - 1


def loft(part, island, rings, ts, kind, meta=None, boost=1.0, mat=0, u_list=None):
    """Loft rings ((n,3) arrays or (3,) poles) into quads/fans with a UV island.

    ts: one scalar per ring (segment fraction / path fraction) kept for texturing.
    u_list: ring parameter of each ring point (n+1 values, 0..1); uniform if None.
    """
    n = max(len(r) for r in rings if np.ndim(r) == 2)
    if u_list is None:
        u_list = np.arange(n + 1) / float(n)
    u_list = np.asarray(u_list, dtype=np.float64)
    K = len(rings)
    G = np.zeros((K, n + 1, 3))
    for k, r in enumerate(rings):
        if np.ndim(r) == 1:
            G[k, :] = r
        else:
            G[k, :n] = r
            G[k, n] = r[0]
    seg = np.linalg.norm(G[1:, :n] - G[:-1, :n], axis=2).mean(axis=1)
    vk = np.concatenate([[0.0], np.cumsum(np.maximum(seg, 1e-5))])
    length = float(vk[-1])
    vk /= length
    perims = np.linalg.norm(G[:, 1:] - G[:, :-1], axis=2).sum(axis=1)
    perim = float(np.percentile(perims, 85))

    idx = []
    for r in rings:
        if np.ndim(r) == 1:
            idx.append([part.vert(r)])
        else:
            idx.append([part.vert(p) for p in r])
    faces = []
    quad_bands = {}
    for k in range(K - 1):
        A, B = idx[k], idx[k + 1]
        va, vb = vk[k], vk[k + 1]
        for i in range(n):
            j = (i + 1) % n
            ui, uj = u_list[i], u_list[i + 1]
            um = 0.5 * (ui + uj)
            if len(A) == 1 and len(B) == 1:
                continue
            if len(A) == 1:
                faces.append([(A[0], B[j], B[i]), [(um, va), (uj, vb), (ui, vb)]])
            elif len(B) == 1:
                faces.append([(A[i], A[j], B[0]), [(ui, va), (uj, va), (um, vb)]])
            else:
                faces.append([(A[i], A[j], B[j], B[i]), [(ui, va), (uj, va), (uj, vb), (ui, vb)]])
                quad_bands.setdefault(k, len(faces) - 1)
    # outward orientation from one quad of the band nearest the middle
    flipped = False
    mid_face = None
    if quad_bands:
        kb = min(quad_bands, key=lambda kk: abs(kk - (K - 2) * 0.5))
        mid_face = (quad_bands[kb], kb)
    if mid_face is not None:
        fi, k = mid_face
        vs = [part.V[i] for i in faces[fi][0]]
        nrm_f = np.zeros(3)
        for a in range(len(vs)):
            p, q = vs[a], vs[(a + 1) % len(vs)]
            nrm_f += np.cross(p, q)
        cen = np.mean(vs, axis=0)
        rc = G[k, :n].mean(axis=0)
        if np.dot(nrm_f, cen - rc) < 0:
            flipped = True
    for f in faces:
        vt, uvs = f
        if flipped:
            vt, uvs = tuple(reversed(vt)), list(reversed(uvs))
        part.F.append((vt, mat, [(island, u, v) for (u, v) in uvs]))

    # grid normals for texturing (outward)
    du = np.roll(G[:, :n], -1, axis=1) - np.roll(G[:, :n], 1, axis=1)
    dv = np.gradient(G[:, :n], axis=0)
    N = np.cross(du, dv) * (-1.0 if flipped else 1.0)
    ln = np.linalg.norm(N, axis=2)
    for k in range(K):
        bad = ln[k] < 1e-9
        if bad.any():
            kk = k + 1 if k + 1 < K else k - 1
            d = G[k, :n] - G[kk, :n].mean(axis=0)
            N[k, bad] = d[bad]
    N /= np.maximum(np.linalg.norm(N, axis=2, keepdims=True), 1e-12)
    N = np.concatenate([N, N[:, :1]], axis=1)
    assert island not in RECTS, island
    RECTS[island] = dict(G=G, N=N, vk=vk, tk=np.asarray(ts, dtype=np.float64), u_list=u_list,
                         n=n, kind=kind, meta=meta or {}, w_m=perim, h_m=length, boost=boost)
    return G


def add_spike(part, base, direction, length, rb):
    d = nrm(direction)
    a = nrm(np.cross(d, [0.0, 1.0, 0.0]) if abs(d[1]) < 0.9 else np.cross(d, [1.0, 0.0, 0.0]))
    b = np.cross(d, a)
    pts = [base + (a * math.cos(k * 2.0943951) + b * math.sin(k * 2.0943951)) * rb for k in range(3)]
    apex = base + d * length
    vi = [part.vert(p) for p in pts]
    va = part.vert(apex)
    cell = BRISTLE_COUNT[0]
    BRISTLE_COUNT[0] += 1
    for k in range(3):
        i0, i1 = vi[k], vi[(k + 1) % 3]
        uvs = [(0.06 + 0.29 * k, 0.06), (0.06 + 0.29 * (k + 1), 0.06), (0.5, 0.94)]
        vt = (i0, i1, va)
        p0, p1 = part.V[i0], part.V[i1]
        if np.dot(np.cross(p1 - p0, apex - p0), 0.5 * (p0 + p1) - base) < 0:
            vt, uvs = tuple(reversed(vt)), list(reversed(uvs))
        part.F.append((vt, 0, [(("bristle", cell), u, v) for (u, v) in uvs]))


# ============================================================ leg segments
# Station rows: (mode, value, radius factor); mode p = metres from the joint
# (negative = inside the parent), f = fraction of the segment, d = metres
# before the child joint.  "pole" rows close the tube.
PROF = {
    "coxa": [("pole", "p", -0.046), ("p", -0.040, 0.78), ("p", 0.0, 0.96), ("f", 0.45, 1.0),
             ("d", 0.036, 0.93), ("d", 0.022, 0.86), ("d", 0.011, 0.96), ("pole", "d", 0.0)],
    "femur": [("pole", "p", -0.034), ("p", -0.030, 0.62), ("p", 0.012, 0.90), ("f", 0.20, 1.07),
              ("f", 0.55, 0.97), ("d", 0.056, 0.93), ("d", 0.031, 0.90), ("d", 0.017, 1.06),
              ("pole", "d", 0.0)],
    "patella": [("pole", "p", -0.030), ("p", -0.026, 0.62), ("p", 0.010, 0.92), ("f", 0.42, 1.0),
                ("d", 0.036, 0.95), ("d", 0.023, 0.89), ("d", 0.012, 1.04), ("pole", "d", 0.0)],
    "tarsus": [("pole", "p", -0.028), ("p", -0.024, 0.62), ("p", 0.010, 0.92), ("f", 0.22, 1.0),
               ("f", 0.48, 0.84), ("f", 0.72, 0.58), ("f", 0.88, 0.32), ("pole", "f", 1.0)],
    "palptip": [("pole", "p", -0.026), ("p", -0.022, 0.62), ("p", 0.010, 0.92), ("f", 0.30, 1.0),
                ("f", 0.62, 0.92), ("f", 0.82, 0.70), ("f", 0.94, 0.40), ("pole", "f", 1.0)],
}
PROF["tibia"] = PROF["femur"]
PROF["palpfemur"] = PROF["femur"]


def _station_t(mode, val, L):
    if mode == "p":
        return val / L
    if mode == "f":
        return val
    return 1.0 - val / L


# (radius, taper to, sides) per segment kind
SEG_DIM = {
    "coxa": (0.064, 0.92, 8),
    "femur": (0.060, 0.86, 10),
    "patella": (0.055, 0.95, 8),
    "tibia": (0.052, 0.72, 10),
    "tarsus": (0.037, 1.0, 8),
}

# (t, u, length) spikes per segment kind; u: 0 ventral, 0.25/0.75 sides, 0.5 dorsal
SPIKES = {
    "femur": [(0.20, 0.30, 0.046), (0.31, 0.70, 0.042), (0.44, 0.50, 0.052), (0.57, 0.28, 0.046),
              (0.69, 0.72, 0.046), (0.81, 0.48, 0.040), (0.26, 0.86, 0.040), (0.50, 0.14, 0.040),
              (0.75, 0.88, 0.036)],
    "patella": [(0.42, 0.52, 0.036), (0.62, 0.30, 0.030)],
    "tibia": [(0.14, 0.30, 0.046), (0.26, 0.70, 0.046), (0.39, 0.50, 0.050), (0.52, 0.26, 0.046),
              (0.64, 0.74, 0.042), (0.76, 0.40, 0.040), (0.87, 0.62, 0.036), (0.20, 0.86, 0.040),
              (0.46, 0.12, 0.040), (0.70, 0.90, 0.035)],
    "tarsus": [(0.18, 0.30, 0.030), (0.32, 0.70, 0.028), (0.46, 0.50, 0.024)],
    "palpfemur": [(0.45, 0.50, 0.030), (0.70, 0.30, 0.026)],
    "patella_p": [(0.5, 0.6, 0.024)],
}


def tube_segment(part, island, J, C, kind, R, taper, n, sgn, curve=None, spikes=None,
                 band=True, boost=1.0, prof_kind=None, up_hint=None, ex=0.90, keel=0.10,
                 amber_tip=False):
    """Leg-like tube from joint J to child C (curve: optional bezier control)."""
    prof = PROF[prof_kind or kind]
    if curve is None:
        L = float(np.linalg.norm(C - J))
    else:
        ts_ = np.linspace(0, 1, 33)
        pts_ = [(1 - t) ** 2 * J + 2 * t * (1 - t) * curve + t * t * C for t in ts_]
        L = float(sum(np.linalg.norm(pts_[i + 1] - pts_[i]) for i in range(32)))
    stations = []
    for row in prof:
        if row[0] == "pole":
            stations.append((_station_t(row[1], row[2], L), 0.0))
        else:
            stations.append((_station_t(row[0], row[1], L), row[2]))
    tt = [s[0] for s in stations]
    assert all(tt[i] < tt[i + 1] for i in range(len(tt) - 1)), (island, tt)
    D = C - J
    hint_up = np.array([0.0, 1.0, 0.0]) if up_hint is None else up_hint
    outward = np.array([D[0], 0.0, D[2]])
    outward = nrm(outward) if np.linalg.norm(outward) > 1e-6 else np.array([1.0, 0.0, 0.0])

    def center(t):
        if curve is None:
            return J + D * t
        tc = min(max(t, 0.0), 1.0)
        p = (1 - tc) ** 2 * J + 2 * tc * (1 - tc) * curve + tc * tc * C
        if t < 0.0:
            p = J + nrm(curve - J) * (t * L)
        return p

    def tangent(t):
        if curve is None:
            return nrm(D)
        tc = min(max(t, 0.0), 1.0)
        return nrm(2 * (1 - tc) * (curve - J) + 2 * tc * (C - curve))

    def radius(t):
        rf = np.interp(t, [s[0] for s in stations], [s[1] for s in stations])
        tap = lerp(1.0, taper, float(smoothstep(0.08, 0.95, t)))
        return R * rf * tap

    u_list = np.arange(n + 1) / float(n)
    uu = u_list[:n]
    ang = 2.0 * np.pi * uu
    keel_f = 1.0 + keel * np.exp(-((uu - 0.5) / 0.07) ** 2)
    rings = []
    for (t, rf) in stations:
        c = center(t)
        if rf == 0.0:
            rings.append(c)
            continue
        f = tangent(t)
        side, up = frame(f, hint_up, sgn, alt_hint=outward)
        r = radius(t)
        pts = (c[None, :] + side[None, :] * (np.sin(ang) * r * ex * keel_f)[:, None]
               - up[None, :] * (np.cos(ang) * r * keel_f)[:, None])
        rings.append(pts)
    loft(part, island, rings, tt, "leg",
         meta=dict(L=L, band=band, tarsus=(kind == "tarsus"), seg=kind, amber_tip=amber_tip), boost=boost)
    for (t, u, ln) in (spikes or []):
        c = center(t)
        f = tangent(t)
        side, up = frame(f, hint_up, sgn, alt_hint=outward)
        a = 2.0 * np.pi * u
        o = nrm(side * math.sin(a) * ex - up * math.cos(a))
        base = c + o * (radius(t) * 0.86)
        dirn = o * 0.78 + f * 0.70
        if inside_abdomen(base + nrm(dirn) * ln, margin=0.012):
            continue        # a bristle that would stab into the abdomen at rest
        add_spike(part, base, dirn, ln, 0.0055)
    return L


def inside_abdomen(pt, margin=0.0):
    """True when pt is inside the abdomen shell (grown by margin), using the
    shell's own cross-section ring at pt's z."""
    z = float(pt[2])
    if not (ABD_SORTED[0][0] < z < ABD_SORTED[-1][0]):
        return False
    ring = abd_ring(z)
    ym = ring[:, 1].mean()
    poly = np.stack([ring[:, 0] * (1.0 + margin / 0.3), ym + (ring[:, 1] - ym) * (1.0 + margin / 0.25)], axis=1)
    x, y = poly[:, 0], poly[:, 1]
    x2, y2 = np.roll(x, -1), np.roll(y, -1)
    px, py = float(pt[0]), float(pt[1])
    hit = ((y > py) != (y2 > py)) & (px < (x2 - x) * (py - y) / (y2 - y + 1e-12) + x)
    return bool(hit.sum() % 2 == 1)


SEGS = ["Coxa", "Femur", "Patella", "Tibia", "Tarsus"]


def foot_tip(J3, J4):
    h = np.array([J4[0] - J3[0], 0.0, J4[2] - J3[2]])
    h = nrm(h)
    return np.array([J4[0] + h[0] * 0.095, 0.0, J4[2] + h[2] * 0.095])


def build_leg(side, n):
    sgn = 1.0 if side == "R" else -1.0
    J = [RIG["Leg%s%d_%s" % (side, n, s)] for s in SEGS]
    tip = foot_tip(J[3], J[4])
    ctrl = J[4] + nrm(J[4] - J[3]) * 0.055
    ends = [J[1], J[2], J[3], J[4], tip]
    for i, s in enumerate(SEGS):
        name = "Leg%s%d_%s" % (side, n, s)
        kind = s.lower()
        R, taper, sides = SEG_DIM[kind]
        p = Part(name, J[i])
        tube_segment(p, name, J[i], ends[i], kind, R, taper, sides, sgn,
                     curve=ctrl if kind == "tarsus" else None,
                     spikes=SPIKES.get(kind), band=(kind != "tarsus"))


# ============================================================ cephalothorax
# (z, half-width, y top, y bottom, y of the widest line)
CEPH = [
    (-0.060, 0.030, 0.462, 0.410, 0.436),
    (-0.040, 0.105, 0.500, 0.365, 0.432),
    (-0.005, 0.170, 0.543, 0.328, 0.426),
    (0.055, 0.224, 0.583, 0.302, 0.420),
    (0.135, 0.255, 0.618, 0.291, 0.416),
    (0.215, 0.265, 0.628, 0.288, 0.415),
    (0.295, 0.259, 0.624, 0.288, 0.416),
    (0.360, 0.246, 0.630, 0.290, 0.420),
    (0.430, 0.226, 0.645, 0.293, 0.430),
    (0.490, 0.199, 0.641, 0.300, 0.440),
    (0.540, 0.166, 0.618, 0.318, 0.450),
    (0.575, 0.127, 0.584, 0.348, 0.458),
    (0.598, 0.078, 0.548, 0.388, 0.463),
    (0.612, 0.022, 0.505, 0.440, 0.470),
]
_half = [0.0, 0.06, 0.12, 0.175, 0.215, 0.245, 0.265, 0.283, 0.30, 0.34, 0.40, 0.45]
CEPH_U = np.array(_half + [0.5] + [1.0 - u for u in reversed(_half[1:])] + [1.0])


def ceph_ring(z, scale=1.0, bow=0.0):
    """Cross-section ring of the carapace at z.  bow > 0 pulls the dorsal half of
    the ring backwards (a V along the cervical groove) and evaluates the
    section at each point's own z, so the ring stays on the surface."""
    uu = CEPH_U[:-1]
    th = 2.0 * np.pi * uu
    sx, sy = np.sin(th), -np.cos(th)
    zz = z - bow * np.maximum(sy, 0.0) ** 1.6
    out = []
    for i in range(len(uu)):
        w, yt, yb, ym = cr_interp(CEPH, zz[i])
        x = w * np.sign(sx[i]) * abs(sx[i]) ** 0.82
        y = ym + (yt - ym) * abs(sy[i]) ** 0.80 if sy[i] >= 0 else ym - (ym - yb) * abs(sy[i]) ** 0.45
        lip = 1.0 + 0.045 * math.exp(-((sy[i] - 0.21) / 0.09) ** 2) - 0.022 * math.exp(-((sy[i] + 0.12) / 0.14) ** 2)
        out.append((x * lip * scale, ym + (y - ym) * scale, zz[i]))
    return np.array(out)


def ceph_pole(z):
    w, yt, yb, ym = cr_interp(CEPH, z)
    return np.array([0.0, ym, z])


def build_body_head():
    body = Part("Body", RIG["Body"])
    zs = [-0.052, -0.040, -0.020, 0.005, 0.045, 0.095, 0.150, 0.210, 0.270, 0.330, 0.372]
    rings = [ceph_pole(-0.064)] + [ceph_ring(z) for z in zs] + [ceph_pole(0.386)]
    ts = [-0.064] + zs + [0.386]
    loft(body, "Body", rings, ts, "ceph", boost=1.35, u_list=CEPH_U)

    head = Part("Head", RIG["Head"])
    hz = [0.318, 0.329, 0.360, 0.405, 0.455, 0.500, 0.540, 0.570, 0.592, 0.606]
    scales = [0.962, 1.036, 1.014, 1.003, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0]
    bows = [0.085, 0.085, 0.070, 0.045, 0.022, 0.008, 0.0, 0.0, 0.0, 0.0]
    rings = ([ceph_pole(0.302)] + [ceph_ring(z, s, b) for z, s, b in zip(hz, scales, bows)]
             + [np.array([0.0, 0.468, 0.617])])
    ts = [0.302] + hz + [0.617]
    loft(head, "Head", rings, ts, "ceph", boost=1.6, u_list=CEPH_U)
    return head


# eyes: (x, y, radius) on the right half, mirrored
EYES = [(0.034, 0.505, 0.021), (0.083, 0.497, 0.0165), (0.042, 0.556, 0.0155), (0.093, 0.546, 0.0145)]
EYE_CENTERS = []


def build_eyes(head):
    verts = [tuple(v) for v in head.V]
    polys = [f[0] for f in head.F]
    bvh = BVHTree.FromPolygons(verts, polys)
    dirv = Vector(nrm([0.0, -0.30, -1.0]))
    k = 0
    for sgn in (1.0, -1.0):
        for (x, y, r) in EYES:
            origin = Vector((sgn * x, y + 0.30, 1.6))
            hit = bvh.ray_cast(origin, dirv)
            if hit[0] is None:
                raise RuntimeError("eye ray missed the head at x=%.3f y=%.3f" % (x, y))
            p = np.array(hit[0])
            nn = nrm(np.array(hit[1]) * 0.75 + np.array([0.0, 0.10, 1.0]) * 0.25)
            fwd = nn
            side, up = frame(fwd, np.array([0.0, 1.0, 0.0]), sgn)
            m = 8
            a = 2.0 * np.pi * np.arange(m) / m
            circ = side[None, :] * np.sin(a)[:, None] - up[None, :] * np.cos(a)[:, None]
            r0 = (p - nn * 0.35 * r)[None, :] + circ * r
            r1 = (p + nn * 0.32 * r)[None, :] + circ * r * 0.86
            r2 = (p + nn * 0.62 * r)[None, :] + circ * r * 0.52
            pole = p + nn * 0.76 * r
            k += 1
            loft(head, "Eye%d" % k, [r0, r1, r2, pole], [0, 0.4, 0.75, 1], "eye", boost=1.0, mat=1)
            EYE_CENTERS.append((p, r))


# ============================================================ abdomen
# (z, half-width, y top, y bottom)
ABD = [
    (-0.025, 0.075, 0.505, 0.405),
    (-0.055, 0.130, 0.565, 0.372),
    (-0.100, 0.172, 0.635, 0.348),
    (-0.165, 0.208, 0.705, 0.330),
    (-0.245, 0.245, 0.765, 0.315),
    (-0.335, 0.288, 0.810, 0.305),
    (-0.430, 0.330, 0.838, 0.300),
    (-0.525, 0.356, 0.845, 0.302),
    (-0.615, 0.354, 0.838, 0.310),
    (-0.700, 0.326, 0.812, 0.325),
    (-0.770, 0.278, 0.770, 0.348),
    (-0.825, 0.212, 0.715, 0.378),
    (-0.865, 0.140, 0.652, 0.410),
    (-0.890, 0.068, 0.585, 0.442),
]
ABD_SORTED = sorted(ABD, key=lambda s: s[0])
ABD_N = 26


def abd_ring(z):
    w, yt, yb = cr_interp(ABD_SORTED, z)
    ym = yb + 0.50 * (yt - yb)
    th = 2.0 * np.pi * np.arange(ABD_N) / ABD_N
    sx, sy = np.sin(th), -np.cos(th)
    x = w * sx
    y = np.where(sy >= 0, ym + (yt - ym) * np.abs(sy) ** 0.92, ym - (ym - yb) * np.abs(sy) ** 0.80)
    return np.stack([x, y, np.full_like(x, z)], axis=1)


def abd_surface(u, s):
    """Point/normal on the abdomen grid at ring param u, station fraction s (0 front .. 1 back)."""
    g = RECTS["Abdomen"]
    G, N, vk = g["G"], g["N"], g["vk"]
    kf = s * (G.shape[0] - 1)
    k0 = int(min(max(math.floor(kf), 0), G.shape[0] - 2))
    fk = kf - k0
    i_f = u * g["n"]
    i0 = int(min(max(math.floor(i_f), 0), g["n"] - 1))
    fi = i_f - i0
    P = ((G[k0, i0] * (1 - fi) + G[k0, i0 + 1] * fi) * (1 - fk) + (G[k0 + 1, i0] * (1 - fi) + G[k0 + 1, i0 + 1] * fi) * fk)
    Nn = ((N[k0, i0] * (1 - fi) + N[k0, i0 + 1] * fi) * (1 - fk) + (N[k0 + 1, i0] * (1 - fi) + N[k0 + 1, i0 + 1] * fi) * fk)
    return P, nrm(Nn)


def build_abdomen():
    p = Part("Abdomen", RIG["Abdomen"])
    zs = [s[0] for s in ABD]
    rings = [np.array([0.0, 0.455, -0.012])] + [abd_ring(z) for z in zs] + [np.array([0.0, 0.500, -0.902])]
    ts = [-0.012] + zs + [-0.902]
    loft(p, "Abdomen", rings, ts, "abd", boost=1.7)
    # bristles along the flanks and round the tail
    K = len(rings)
    for (u, s, ln) in [(0.23, 0.30, 0.045), (0.27, 0.42, 0.05), (0.21, 0.55, 0.05), (0.26, 0.66, 0.048),
                       (0.22, 0.77, 0.045), (0.30, 0.86, 0.04), (0.36, 0.93, 0.035), (0.18, 0.88, 0.035)]:
        for uu in (u, 1.0 - u):
            P_, N_ = abd_surface(uu, s)
            add_spike(p, P_ - N_ * 0.004, N_ * 0.85 + np.array([0.0, 0.05, -0.55]), ln, 0.0065)
    return p


# ============================================================ chelicerae + pedipalps
CHEL = [
    (0.068, 0.486, 0.520, 0.0), (0.072, 0.482, 0.532, 0.044), (0.080, 0.468, 0.567, 0.064),
    (0.092, 0.440, 0.610, 0.083), (0.099, 0.395, 0.642, 0.086), (0.101, 0.342, 0.652, 0.077),
    (0.098, 0.293, 0.645, 0.056), (0.094, 0.262, 0.636, 0.041), (0.093, 0.250, 0.634, 0.034),
    (0.099, 0.215, 0.646, 0.032), (0.104, 0.170, 0.652, 0.027), (0.100, 0.128, 0.642, 0.021),
    (0.084, 0.093, 0.618, 0.014), (0.060, 0.074, 0.592, 0.008), (0.038, 0.068, 0.568, 0.0),
]
CHEL_FANG_NODE = 8


def build_chelicera(side):
    sgn = 1.0 if side == "R" else -1.0
    name = "Chelicera_%s" % side
    p = Part(name, RIG[name])
    nodes = [np.array([sgn * a, b, c]) for (a, b, c, _r) in CHEL]
    radii = [r for (_a, _b, _c, r) in CHEL]
    cum = [0.0]
    for i in range(1, len(nodes)):
        cum.append(cum[-1] + float(np.linalg.norm(nodes[i] - nodes[i - 1])))
    tot = cum[-1]
    ts = [c / tot for c in cum]
    n = 10
    ang = 2.0 * np.pi * np.arange(n) / n
    rings = []
    for i, (c, r) in enumerate(zip(nodes, radii)):
        if r == 0.0:
            rings.append(c)
            continue
        f = nrm(nodes[min(i + 1, len(nodes) - 1)] - nodes[max(i - 1, 0)])
        sd, up = frame(f, np.array([0.0, 0.0, 1.0]), sgn, alt_hint=np.array([0.0, 1.0, 0.0]))
        kx = 1.0 if i < CHEL_FANG_NODE else 0.86
        rings.append(c[None, :] + (sd[None, :] * (np.sin(ang) * kx)[:, None] - up[None, :] * np.cos(ang)[:, None]) * r)
    loft(p, name, rings, ts, "chel", meta=dict(sf=ts[CHEL_FANG_NODE]), boost=1.5)
    # short hairs on the front of the basal segment
    for (i, u, ln) in [(3, 0.50, 0.030), (4, 0.38, 0.032), (4, 0.64, 0.030), (5, 0.50, 0.030), (5, 0.30, 0.026)]:
        c = nodes[i]
        f = nrm(nodes[i + 1] - nodes[i - 1])
        sd, up = frame(f, np.array([0.0, 0.0, 1.0]), sgn, alt_hint=np.array([0.0, 1.0, 0.0]))
        a = 2.0 * np.pi * u
        o = nrm(sd * math.sin(a) - up * math.cos(a))
        add_spike(p, c + o * radii[i] * 0.88, o * 0.7 + np.array([0.0, -0.75, 0.0]), ln, 0.0045)


PALP = [(0.112, 0.338, 0.462), None, (0.200, 0.372, 0.612), (0.222, 0.300, 0.692), (0.226, 0.150, 0.735)]


def build_pedipalp(side):
    sgn = 1.0 if side == "R" else -1.0
    name = "Pedipalp_%s" % side
    J = RIG[name]
    pts = []
    for q in PALP:
        pts.append(J.copy() if q is None else np.array([sgn * q[0], q[1], q[2]]))
    p = Part(name, J)
    specs = [("coxa", 0.038, 0.92, 8, None, "coxa"),
             ("femur", 0.035, 0.88, 8, SPIKES["palpfemur"], "palpfemur"),
             ("patella", 0.033, 0.92, 8, SPIKES["patella_p"], "patella"),
             ("tarsus", 0.031, 1.0, 8, None, "palptip")]
    for i, (kind, R, taper, sides, spk, prof) in enumerate(specs):
        tube_segment(p, "%s_%d" % (name, i), pts[i], pts[i + 1], kind, R, taper, sides, sgn,
                     spikes=spk, band=(i < 3), boost=1.2, prof_kind=prof,
                     up_hint=np.array([0.0, 1.0, 0.0]), amber_tip=(i == 3))


# ============================================================ build geometry
log("building geometry")
build_body_head()
_head = [p for p in PARTS if p.name == "Head"][0]
build_eyes(_head)
build_abdomen()
for s in ("L", "R"):
    build_chelicera(s)
    build_pedipalp(s)
for s in ("L", "R"):
    for n in (1, 2, 3, 4):
        build_leg(s, n)

TRIS = sum(len(f[0]) - 2 for p in PARTS for f in p.F)
log("parts %d, triangles %d, bristle cells %d" % (len(PARTS), TRIS, BRISTLE_COUNT[0]))

# ============================================================ UV atlas packing
PAD = 4
GAP = 2 * PAD + 3
BR_CELL = 10
BR_COLS = 48


def pack(density):
    sizes = {}
    for k, r in RECTS.items():
        w = max(6, int(round(r["w_m"] * density * r["boost"])))
        h = max(6, int(round(r["h_m"] * density * r["boost"])))
        sizes[k] = (w, h)
    rows = int(math.ceil(BRISTLE_COUNT[0] / float(BR_COLS)))
    sizes["__bristle"] = (BR_COLS * BR_CELL, rows * BR_CELL)
    best = None
    for key in (lambda k: (-sizes[k][1], -sizes[k][0]), lambda k: (-sizes[k][0] * sizes[k][1],),
                lambda k: (-sizes[k][0], -sizes[k][1])):
        pos, used = skyline(sizes, sorted(sizes, key=key))
        if best is None or used < best[1]:
            best = (pos, used)
    return best


def skyline(sizes, order):
    """Skyline packer: each island goes where its top edge ends lowest."""
    from numpy.lib.stride_tricks import sliding_window_view
    sky = np.zeros(TEX, dtype=np.int64)
    pos = {}
    for k in order:
        w, h = sizes[k]
        ww, hh = w + GAP, h + GAP
        xmax = TEX - ww - GAP
        if xmax < 0:
            return pos, 10 ** 9
        win = sliding_window_view(sky, ww).max(axis=1)[:xmax + 1]
        x = int(np.argmin(win + hh))
        y0 = int(win[x])
        pos[k] = (x + GAP, y0 + GAP, w, h)
        sky[x:x + ww] = y0 + hh
    return pos, int(sky.max()) + GAP


density = 420.0
while True:
    POS, used = pack(density)
    if used <= TEX:
        break
    density *= 0.97
log("atlas density %.0f px/m (legs), used rows %d/%d" % (density, used, TEX))
DENSITY = density


def resolve_uv(isl, u, v):
    if isinstance(isl, tuple):
        cell = isl[1]
        bx, by, bw, bh = POS["__bristle"]
        cx = bx + (cell % BR_COLS) * BR_CELL
        cy = by + (cell // BR_COLS) * BR_CELL
        return ((cx + 1 + u * (BR_CELL - 2)) / TEX, (cy + 1 + v * (BR_CELL - 2)) / TEX)
    x, y, w, h = POS[isl]
    return ((x + u * w) / TEX, (y + v * h) / TEX)


# ============================================================ textures
def _hash3(ix, iy, iz, seed):
    h = (ix * 73856093) ^ (iy * 19349663) ^ (iz * 83492791) ^ (seed * 2654435761)
    h = (h ^ (h >> 13)) * 1274126177
    h = h ^ (h >> 16)
    return (h & 0xFFFFFF).astype(np.float64) / float(0xFFFFFF)


def vnoise3(Q, seed):
    C = np.floor(Q).astype(np.int64)
    f = Q - C
    f = f * f * (3.0 - 2.0 * f)
    x, y, z = C[:, 0], C[:, 1], C[:, 2]
    fx, fy, fz = f[:, 0], f[:, 1], f[:, 2]
    c000 = _hash3(x, y, z, seed)
    c100 = _hash3(x + 1, y, z, seed)
    c010 = _hash3(x, y + 1, z, seed)
    c110 = _hash3(x + 1, y + 1, z, seed)
    c001 = _hash3(x, y, z + 1, seed)
    c101 = _hash3(x + 1, y, z + 1, seed)
    c011 = _hash3(x, y + 1, z + 1, seed)
    c111 = _hash3(x + 1, y + 1, z + 1, seed)
    a = lerp(lerp(c000, c100, fx), lerp(c010, c110, fx), fy)
    b = lerp(lerp(c001, c101, fx), lerp(c011, c111, fx), fy)
    return lerp(a, b, fz)


def fbm3(P, freq, octaves, seed, gain=0.5):
    tot = np.zeros(P.shape[0])
    amp, norm = 1.0, 0.0
    for o in range(octaves):
        tot += vnoise3(P * freq * (2.0 ** o) + 17.3 * o, seed + 101 * o) * amp
        norm += amp
        amp *= gain
    return tot / norm


def worley3(P, freq, seed):
    Q = P * freq
    C = np.floor(Q).astype(np.int64)
    F = Q - C
    f1 = np.full(Q.shape[0], 9.0)
    f2 = np.full(Q.shape[0], 9.0)
    cid = np.zeros(Q.shape[0])
    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            for dz in (-1, 0, 1):
                cx, cy, cz = C[:, 0] + dx, C[:, 1] + dy, C[:, 2] + dz
                jx = _hash3(cx, cy, cz, seed)
                jy = _hash3(cx, cy, cz, seed + 1)
                jz = _hash3(cx, cy, cz, seed + 2)
                d = (dx + jx - F[:, 0]) ** 2 + (dy + jy - F[:, 1]) ** 2 + (dz + jz - F[:, 2]) ** 2
                closer = d < f1
                f2 = np.where(closer, f1, np.minimum(f2, d))
                cid = np.where(closer, jx * 0.6 + jz * 0.4, cid)
                f1 = np.where(closer, d, f1)
    return np.sqrt(f1), np.sqrt(f2), cid


KIND_ID = {"leg": 0, "ceph": 1, "abd": 2, "chel": 3, "eye": 4}

# palette (linear)
C_DARK = np.array([0.0048, 0.0051, 0.0066])
C_PLATE = np.array([0.0098, 0.0105, 0.0138])
C_SHEEN = np.array([0.0105, 0.0160, 0.0350])     # metallic tint: gives the cold blue highlights
C_EDGE = np.array([0.045, 0.049, 0.060])
AMBER = np.array([0.66, 0.215, 0.034])
AMBER_DK = np.array([0.30, 0.070, 0.010])
AMBER_FANG = np.array([0.58, 0.20, 0.035])


def srgb_encode(c):
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1.0 / 2.4) - 0.055)


def build_textures():
    S = TEX
    rows_l, cols_l, P_l, N_l, UL_l, VL_l, T_l, K_l, LEN_l, BAND_l, TARS_l, SF_l, SEG_l = ([] for _ in range(13))
    for name, r in RECTS.items():
        x, y, w, h = POS[name]
        cols = np.arange(x - PAD, x + w + PAD)
        rows = np.arange(y - PAD, y + h + PAD)
        ul = (cols + 0.5 - x) / w
        vl = (rows + 0.5 - y) / h
        UL, VL = np.meshgrid(ul, vl)
        RR, CC = np.meshgrid(rows, cols, indexing="ij")
        G, Nn, vk, tk, u_list, n = r["G"], r["N"], r["vk"], r["tk"], r["u_list"], r["n"]
        uw = np.mod(UL, 1.0)
        i_f = np.interp(uw, u_list, np.arange(n + 1))
        k_f = np.interp(np.clip(VL, 0.0, 1.0), vk, np.arange(len(vk)))
        i0 = np.clip(np.floor(i_f).astype(int), 0, n - 1)
        k0 = np.clip(np.floor(k_f).astype(int), 0, len(vk) - 2)
        fi = (i_f - i0)[..., None]
        fk = (k_f - k0)[..., None]

        def bil(A):
            return ((A[k0, i0] * (1 - fi) + A[k0, i0 + 1] * fi) * (1 - fk)
                    + (A[k0 + 1, i0] * (1 - fi) + A[k0 + 1, i0 + 1] * fi) * fk)

        Pp = bil(G)
        Np = bil(Nn)
        Np /= np.maximum(np.linalg.norm(Np, axis=-1, keepdims=True), 1e-9)
        Tp = tk[k0] * (1 - fk[..., 0]) + tk[k0 + 1] * fk[..., 0]
        cnt = RR.size
        rows_l.append(RR.ravel())
        cols_l.append(CC.ravel())
        P_l.append(Pp.reshape(-1, 3))
        N_l.append(Np.reshape(-1, 3))
        UL_l.append(uw.ravel())
        VL_l.append(np.clip(VL, 0, 1).ravel())
        T_l.append(Tp.ravel())
        K_l.append(np.full(cnt, KIND_ID[r["kind"]]))
        m = r["meta"]
        LEN_l.append(np.full(cnt, m.get("L", 1.0)))
        BAND_l.append(np.full(cnt, 1.0 if m.get("band", False) else 0.0))
        TARS_l.append(np.full(cnt, 1.0 if m.get("tarsus", False) else 0.0))
        SF_l.append(np.full(cnt, m.get("sf", 2.0) if r["kind"] == "chel" else (1.0 if m.get("amber_tip") else 0.0)))
        SEG_l.append(np.full(cnt, 1.0 if name == "Body" else 0.0))
    RW = np.concatenate(rows_l)
    CL = np.concatenate(cols_l)
    P = np.concatenate(P_l)
    NN = np.concatenate(N_l)
    UL = np.concatenate(UL_l)
    T = np.concatenate(T_l)
    KD = np.concatenate(K_l)
    LEN = np.concatenate(LEN_l)
    BAND = np.concatenate(BAND_l)
    TARS = np.concatenate(TARS_l)
    SF = np.concatenate(SF_l)
    RID_IS_BODY = np.concatenate(SEG_l)
    M = P.shape[0]
    log("texels %d, evaluating noise" % M)

    n_lo = fbm3(P, 1.0 / 0.09, 3, SEED + 1)
    n_mid = fbm3(P, 1.0 / 0.022, 3, SEED + 2)
    n_hi = fbm3(P, 1.0 / 0.005, 2, SEED + 3)
    n_wear = fbm3(P, 1.0 / 0.012, 3, SEED + 4)
    f1, f2, cid = worley3(P, 1.0 / 0.024, SEED + 5)
    seam = 1.0 - np.clip((f2 - f1) / 0.16, 0.0, 1.0)
    bulge = np.clip((f2 - f1) / 0.55, 0.0, 1.0)
    up = NN[:, 1]

    # crackle strength per part: the carapace dome and chelicerae stay smoother
    CR = np.where(KD == 1, 0.45, np.where(KD == 3, 0.5, np.where(KD == 2, 0.7, 1.0)))
    H = CR * (0.00022 * bulge ** 0.6 - 0.00024 * seam ** 3) + 0.0006 * (n_lo - 0.5) + 0.00006 * (n_hi - 0.5)
    pv = 0.45 + 0.55 * (0.45 * bulge + 0.55 * n_mid)
    ALB = lerp(C_DARK[None, :], C_PLATE[None, :], pv[:, None]) * (0.88 + 0.24 * cid)[:, None]
    ALB *= (1.0 - 0.28 * CR * seam ** 2)[:, None]
    ALB += (C_EDGE * 0.30)[None, :] * (smoothstep(0.66, 0.95, n_wear) * bulge)[:, None]
    RGH = 0.21 + 0.09 * (n_mid - 0.5) * 2 + 0.14 * CR * seam ** 2 + 0.04 * (n_hi - 0.5) + 0.05 * smoothstep(0.6, 0.9, n_wear)
    MET = 0.40 - 0.20 * seam ** 2
    SHEEN = np.zeros(M)

    # ---------------------------------------------------------------- legs / palps
    m = KD == 0
    if m.any():
        t = T[m]
        L = LEN[m]
        ang = 2.0 * np.pi * (UL[m] - 0.5)
        ang = (ang + np.pi) % (2.0 * np.pi) - np.pi
        d_end = (1.0 - t) * L
        d_start = t * L
        keel = np.exp(-(ang / 0.30) ** 2)
        car = np.exp(-((np.abs(ang) - 1.45) / 0.22) ** 2)
        stri = 0.5 + 0.5 * np.cos(ang * 9.0)
        h = 0.0009 * keel + 0.0005 * car + 0.00012 * stri
        notars = 1.0 - TARS[m]
        groove = np.exp(-((d_end - 0.031) / 0.0045) ** 2) * notars
        h -= 0.0013 * groove
        band = smoothstep(0.0005, 0.0035, d_end) * (1.0 - smoothstep(0.019, 0.025, d_end)) * BAND[m]
        bandw = band * np.clip(0.70 + 0.6 * (n_wear[m] - 0.5) * 2, 0.0, 1.0)
        h += 0.0003 * band
        prox = 1.0 - smoothstep(0.004, 0.014, d_start)
        claw = TARS[m] * smoothstep(0.48, 0.74, t)
        alb = ALB[m]
        alb *= lerp(0.55, 1.0, smoothstep(-1.0, 0.3, np.cos(ang)))[:, None]
        alb *= (1.0 - 0.6 * groove)[:, None]
        alb *= (1.0 - 0.5 * prox)[:, None]
        amber = lerp(AMBER_DK[None, :], AMBER[None, :], (0.55 + 0.45 * n_hi[m])[:, None])
        alb = lerp(alb, amber, bandw[:, None])
        alb = lerp(alb, np.array([0.006, 0.0065, 0.009])[None, :], claw[:, None])
        atip = claw * SF[m] * smoothstep(0.62, 0.92, t)
        alb = lerp(alb, AMBER_FANG[None, :] * (0.75 + 0.3 * n_hi[m])[:, None], atip[:, None])
        h = lerp(h + H[m], 0.0003 * keel, claw)
        H[m] = h
        ALB[m] = alb
        RGH[m] = lerp(lerp(RGH[m], 0.46, band), 0.17, claw) + 0.15 * prox
        MET[m] = lerp(lerp(MET[m], 0.0, band), 0.35, claw)
        SHEEN[m] = np.exp(-(ang / 0.75) ** 2) * (1.0 - band) * (1.0 - claw)

    # ---------------------------------------------------------------- cephalothorax
    m = KD == 1
    if m.any():
        x, y, z = P[m, 0], P[m, 1], P[m, 2]
        ax = np.abs(x)
        upm = up[m]
        dz = z - 0.12
        r = np.sqrt(x * x + dz * dz)
        phi = np.arctan2(ax, dz)
        fov = np.exp(-(x / 0.010) ** 2 - (dz / 0.036) ** 2)
        g = np.zeros(m.sum())
        for pk in (0.62, 1.20, 1.80, 2.45):
            dp = phi - pk
            dist = r * np.abs(np.sin(dp))
            g = np.maximum(g, np.exp(-(dist / 0.0095) ** 2) * (np.cos(dp) > 0))
        g *= smoothstep(0.045, 0.085, r) * (1.0 - smoothstep(0.17, 0.25, r)) * smoothstep(0.1, 0.5, upm)
        g *= 1.0 - smoothstep(0.21, 0.25, z)
        between = (1.0 - g) * smoothstep(0.05, 0.10, r) * (1.0 - smoothstep(0.20, 0.26, r)) * smoothstep(0.2, 0.6, upm)
        # crevice on the thorax right behind the head plate's V-shaped lip
        sy_ = np.clip(-np.cos(2.0 * np.pi * UL[m]), 0.0, 1.0)
        z_lip = 0.329 - 0.085 * sy_ ** 1.6
        gc = np.exp(-((z - (z_lip - 0.006)) / 0.007) ** 2) * smoothstep(0.1, 0.4, upm)
        gc *= (RID_IS_BODY[m] if RID_IS_BODY is not None else 1.0)
        ridge = np.exp(-(x / 0.018) ** 2) * smoothstep(0.36, 0.44, z) * smoothstep(0.3, 0.7, upm) * (1.0 - smoothstep(0.54, 0.58, z))
        um = np.abs(UL[m] - 0.5)
        mseam = np.exp(-((um - 0.236) / 0.006) ** 2)
        mlip = np.exp(-((um - 0.217) / 0.010) ** 2)
        stern = smoothstep(-0.55, -0.8, upm)
        sg = np.zeros(m.sum())
        for zc in (0.135, 0.255, 0.375):
            sg = np.maximum(sg, np.exp(-((z - zc) / 0.006) ** 2))
        sg *= stern
        sock = np.zeros(m.sum())
        rim = np.zeros(m.sum())
        for (e, er) in EYE_CENTERS:
            d = np.linalg.norm(P[m] - e[None, :], axis=1)
            sock = np.maximum(sock, smoothstep(er * 1.85, er * 1.15, d))
            rim = np.maximum(rim, np.exp(-((d - er * 1.55) / (er * 0.28)) ** 2))
        h = H[m] - 0.0032 * fov - 0.0019 * g + 0.0007 * between - 0.0016 * gc + 0.0009 * ridge
        h += -0.0013 * mseam + 0.0004 * mlip - 0.0010 * sg + 0.0007 * rim - 0.0006 * sock
        H[m] = h
        alb = ALB[m]
        dark = np.maximum.reduce([g, fov, gc * 0.8, mseam, sg * 0.7, sock])
        alb *= (1.0 - 0.75 * dark)[:, None]
        alb *= lerp(0.6, 1.0, 1.0 - stern)[:, None]
        alb += (C_EDGE * 0.6)[None, :] * (mlip * smoothstep(0.55, 0.85, n_wear[m]))[:, None]
        ALB[m] = alb
        RGH[m] = RGH[m] + 0.25 * dark + 0.18 * stern
        MET[m] = MET[m] * (1.0 - 0.7 * dark) * (1.0 - 0.6 * stern)
        SHEEN[m] = smoothstep(0.15, 0.7, upm) * (1.0 - dark) * (1.0 - sock)

    # ---------------------------------------------------------------- abdomen
    m = KD == 2
    if m.any():
        x, y, z = P[m, 0], P[m, 1], P[m, 2]
        zs_ = np.array([s[0] for s in ABD_SORTED])
        yc = np.interp(z, zs_, np.array([0.5 * (s[2] + s[3]) for s in ABD_SORTED]))
        s = np.clip((-z - 0.012) / 0.89, 0.0, 1.0)
        phi = np.arctan2(x, y - yc)
        aphi = np.abs(phi)
        dm = 1.0 - smoothstep(1.02, 1.22, aphi)
        s_eff = s + 0.055 * aphi ** 2
        w_ = (s_eff - 0.05) / 0.93 * 7.0
        fr = w_ - np.floor(w_)
        valid = ((w_ > 0) & (w_ < 7.0)).astype(np.float64)
        terg = fr ** 1.3 * (1.0 - smoothstep(0.86, 1.0, fr))
        step = np.exp(-(fr / 0.06) ** 2) + np.exp(-((fr - 1.0) / 0.06) ** 2)
        step *= 0.55 + 0.45 * smoothstep(0.35, 0.7, n_lo[m])
        lip = smoothstep(0.78, 0.92, fr) * (1.0 - smoothstep(0.92, 0.99, fr))
        mid = np.exp(-(x / 0.009) ** 2) * dm
        sub = m.copy()
        # flank armour: the tergite rows continue down the sides as overlapping
        # shingles, broken by staggered seams (brick bond) into separate plates
        wl = (s_eff - 0.05) / 0.93 * 7.0
        row = np.floor(wl)
        q = (aphi - 1.08) / 0.50 + 0.5 * np.mod(row, 2.0) + 0.9 * (n_lo[m] - 0.5) + 0.25 * (n_mid[m] - 0.5)
        col = np.floor(q)
        frq = q - col
        seamb = (np.exp(-(frq / 0.035) ** 2) + np.exp(-((frq - 1.0) / 0.035) ** 2)) * (0.5 + 0.5 * smoothstep(0.3, 0.6, n_mid[m]))
        cidb = _hash3(row.astype(np.int64), col.astype(np.int64), np.zeros_like(row, dtype=np.int64), SEED + 9)
        bulb = np.clip(fr ** 1.2 * (1.0 - smoothstep(0.86, 1.0, fr)), 0, 1) * (0.75 + 0.25 * np.sin(np.pi * np.clip(frq, 0, 1)))
        prim = lip
        lat = smoothstep(0.98, 1.22, aphi) * (1.0 - smoothstep(2.05, 2.45, aphi))
        ven = smoothstep(2.2, 2.6, aphi)
        sl = np.exp(-((aphi - 1.11) / 0.03) ** 2) * (1.0 - smoothstep(0.92, 0.99, s))
        h = H[m] * (1.0 - 0.4 * dm)
        h += dm * valid * (0.0026 * terg - 0.0016 * step) - 0.0008 * mid
        h += lat * (0.0024 * bulb - 0.0015 * step - 0.0009 * seamb) - 0.0011 * sl
        h += ven * 0.00025 * np.sin(s * 140.0 + n_mid[m] * 8.0)
        # chevrons: apex forward, arms sweeping back and out
        chev = np.zeros(m.sum())
        core = np.zeros(m.sum())
        jit = 0.011 * (n_mid[m] - 0.5) * 2 + 0.004 * (n_hi[m] - 0.5)
        for (sk, a, th, pm) in [(0.090, 0.21, 0.050, 1.42), (0.305, 0.20, 0.047, 1.30),
                                (0.505, 0.18, 0.040, 0.95), (0.800, 0.14, 0.030, 0.55)]:
            th_e = th * (1.0 - 0.62 * np.clip(aphi / pm, 0.0, 1.0) ** 1.6)
            d = np.abs(s - (sk + a * aphi) + jit)
            arm = 1.0 - smoothstep(pm * 0.78, pm, aphi)
            chev = np.maximum(chev, (1.0 - smoothstep(th_e * 0.70, th_e * 1.05, d)) * arm)
            core = np.maximum(core, (1.0 - smoothstep(th_e * 0.15, th_e * 0.70, d)) * arm)
        hw = lerp(0.036, 0.010, np.clip((s - 0.52) / 0.22, 0.0, 1.0))
        dx_ = np.abs(x) + 0.004 * (n_mid[m] - 0.5)
        sm = smoothstep(0.50, 0.53, s) * (1.0 - smoothstep(0.71, 0.75, s)) * (y > yc)
        chev = np.maximum(chev, (1.0 - smoothstep(hw * 0.75, hw * 1.1, dx_)) * sm)
        core = np.maximum(core, (1.0 - smoothstep(hw * 0.15, hw * 0.75, dx_)) * sm)
        chev *= np.clip(1.0 - 0.75 * smoothstep(0.74, 0.86, n_wear[m]), 0.0, 1.0)
        scratch = np.exp(-((n_wear[m] - 0.5) / 0.010) ** 2) * smoothstep(0.35, 0.7, n_lo[m])
        H[m] = h + 0.0002 * chev
        alb = ALB[m] * lerp(1.0, 0.75 + 0.5 * cidb, lat)[:, None]
        alb += (C_EDGE * 0.8)[None, :] * (np.clip(dm * valid + lat, 0, 1) * lip * (0.45 + 0.55 * n_mid[m]))[:, None]
        alb *= (1.0 - 0.65 * np.clip(np.clip(dm * valid + lat, 0, 1) * step + 0.8 * seamb * lat + sl + 0.6 * mid, 0, 1))[:, None]
        alb *= lerp(1.0, 0.55, ven)[:, None]
        amber = lerp(AMBER_DK[None, :] * 1.25, AMBER[None, :] * (0.92 + 0.16 * n_hi[m])[:, None],
                     np.clip(0.30 + 0.55 * core + 0.25 * terg + 0.2 * (n_mid[m] - 0.5), 0, 1)[:, None])
        amber *= (1.0 - 0.55 * (dm * valid * step) - 0.45 * scratch)[:, None]
        alb = lerp(alb, amber, chev[:, None])
        ALB[m] = alb
        RGH[m] = lerp(RGH[m] + 0.25 * ven + 0.2 * seamb * lat, 0.44, chev)
        MET[m] = lerp(MET[m] * (1.0 - 0.7 * ven), 0.0, chev)
        SHEEN[m] = np.clip(dm * valid * (0.35 + 0.65 * terg) * (1.0 - step) + 0.5 * lat * bulb, 0, 1)

    # ---------------------------------------------------------------- chelicerae
    m = KD == 3
    if m.any():
        t = T[m]
        sf = SF[m]
        fs = np.clip((t - sf) / (1.0 - sf), 0.0, 1.0)
        fang = (t > sf).astype(np.float64)
        ang = 2.0 * np.pi * (UL[m] - 0.5)
        ang = (ang + np.pi) % (2.0 * np.pi) - np.pi
        ridge = np.exp(-(ang / 0.35) ** 2) + 0.6 * np.exp(-((np.abs(ang) - 1.2) / 0.25) ** 2)
        joint = np.exp(-((t - sf) / 0.018) ** 2)
        tip = smoothstep(0.28, 0.85, fs) * fang
        alb = ALB[m]
        alb = lerp(alb, np.array([0.007, 0.007, 0.009])[None, :], fang[:, None])
        alb = lerp(alb, AMBER_FANG[None, :] * (0.8 + 0.3 * n_hi[m])[:, None], tip[:, None])
        alb = lerp(alb, AMBER_DK[None, :] * 0.8, (joint * 0.7)[:, None])
        ALB[m] = alb
        H[m] = lerp(H[m] + 0.0008 * ridge, 0.0002 * ridge, fang) - 0.001 * joint
        RGH[m] = lerp(RGH[m], 0.18, fang)
        MET[m] = lerp(MET[m], 0.0, tip)
        SHEEN[m] = np.clip(0.4 + 0.6 * ridge, 0, 1) * (1 - fang)

    # ---------------------------------------------------------------- eyes (own material)
    m = KD == 4
    if m.any():
        ALB[m] = AMBER[None, :]
        H[m] = 0.0
        RGH[m] = 0.1
        MET[m] = 0.0

    # cold blue sheen: on plate crowns / leg keels the chitin turns into a dark
    # blue, more metallic film, so the specular highlights come out blue
    amb_free = np.ones(M)
    sh = np.clip(SHEEN, 0.0, 1.0) * smoothstep(0.25, 0.75, n_lo * 0.6 + n_mid * 0.4 + 0.15)
    sh *= (KD != 4)
    lum = ALB.max(axis=1)
    amb_free = (lum < 0.08).astype(np.float64)          # never tint amber marks
    sh *= amb_free
    ALB = lerp(ALB, C_SHEEN[None, :] * (0.7 + 0.5 * n_mid)[:, None], (0.65 * sh)[:, None])
    MET = lerp(MET, 0.55, sh)
    RGH = RGH - 0.04 * sh

    AO = np.clip(lerp(0.62, 1.0, smoothstep(-0.9, 0.35, up)) * (1.0 - 0.45 * seam ** 2), 0.0, 1.0)
    ALB *= lerp(0.80, 1.0, AO)[:, None]
    RGH = np.clip(RGH, 0.08, 0.95)
    MET = np.clip(MET, 0.0, 1.0)

    # ---------------------------------------------------------------- scatter to images
    alb_img = np.zeros((S, S, 3))
    h_img = np.zeros((S, S))
    p_img = np.zeros((S, S, 3))
    rgh_img = np.full((S, S), 0.5)
    met_img = np.zeros((S, S))
    ao_img = np.ones((S, S))
    mask = np.zeros((S, S), dtype=bool)
    alb_img[RW, CL] = ALB
    h_img[RW, CL] = H
    p_img[RW, CL] = P
    rgh_img[RW, CL] = RGH
    met_img[RW, CL] = MET
    ao_img[RW, CL] = AO
    mask[RW, CL] = True

    # bristle cells: dark, a little lighter towards the tips
    bx, by, bw, bh = POS["__bristle"]
    cv = ((np.arange(bh) % BR_CELL) + 0.5) / BR_CELL
    tipc = lerp(np.array([0.005, 0.005, 0.007]), np.array([0.030, 0.026, 0.024]), cv[:, None] ** 1.5)
    alb_img[by:by + bh, bx:bx + bw] = tipc[:, None, :]
    rgh_img[by:by + bh, bx:bx + bw] = 0.42
    met_img[by:by + bh, bx:bx + bw] = 0.15
    ao_img[by:by + bh, bx:bx + bw] = 0.9
    mask[by:by + bh, bx:bx + bw] = True

    # ---------------------------------------------------------------- normal map (OpenGL +Y)
    def slope(axis):
        hp = np.roll(h_img, -1, axis=axis)
        hm = np.roll(h_img, 1, axis=axis)
        pp = np.roll(p_img, -1, axis=axis)
        pm_ = np.roll(p_img, 1, axis=axis)
        ds = np.linalg.norm(pp - pm_, axis=2) * 0.5
        return np.clip((hp - hm) * 0.5 / np.maximum(ds, 0.0006), -2.5, 2.5)

    su = slope(1)
    sv = slope(0)
    nz = np.ones_like(su)
    inv = 1.0 / np.sqrt(su * su + sv * sv + 1.0)
    nmap = np.stack([-su * inv, -sv * inv, nz * inv], axis=2)
    nmap[~mask] = (0.0, 0.0, 1.0)
    if True:
        bm = np.zeros((S, S), dtype=bool)
        bm[by:by + bh, bx:bx + bw] = True
        nmap[bm] = (0.0, 0.0, 1.0)

    # ---------------------------------------------------------------- gutter dilation
    def dilate(img, msk, iters):
        img = img.copy()
        msk = msk.copy()
        for _ in range(iters):
            if msk.all():
                break
            acc = np.zeros_like(img)
            cnt = np.zeros(msk.shape)
            for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                rm = np.roll(msk, (dy, dx), axis=(0, 1))
                acc += np.roll(img, (dy, dx), axis=(0, 1)) * rm[..., None]
                cnt += rm
            fill = (~msk) & (cnt > 0)
            img[fill] = acc[fill] / cnt[fill][:, None]
            msk |= fill
        return img, msk

    packed = np.concatenate([alb_img, nmap, rgh_img[..., None], met_img[..., None], ao_img[..., None]], axis=2)
    packed, msk2 = dilate(packed, mask, 6)
    packed[~msk2, 0:3] = C_DARK
    packed[~msk2, 3:6] = (0.0, 0.0, 1.0)
    packed[~msk2, 6] = 0.5
    packed[~msk2, 7] = 0.0
    packed[~msk2, 8] = 1.0
    alb_img = packed[..., 0:3]
    nm = packed[..., 3:6]
    nm /= np.maximum(np.linalg.norm(nm, axis=2, keepdims=True), 1e-9)
    orm = np.stack([packed[..., 8], packed[..., 6], packed[..., 7]], axis=2)

    def make_img(name, rgb, colorspace, size=S):
        img = bpy.data.images.get(name)
        if img is not None:
            bpy.data.images.remove(img)
        img = bpy.data.images.new(name, size, size, alpha=False)
        img.colorspace_settings.name = colorspace
        buf = np.ones((size, size, 4), dtype=np.float32)
        buf[..., :3] = rgb
        img.pixels.foreach_set(np.ascontiguousarray(buf.ravel()))
        img.file_format = "PNG"
        img.pack()
        return img

    albedo = make_img("black_weaver_albedo", srgb_encode(alb_img), "sRGB")
    normal = make_img("black_weaver_normal", nm * 0.5 + 0.5, "Non-Color")
    # roughness/metallic carry no fine detail worth 1024: box-filter to 512
    orm = orm.reshape(S // 2, 2, S // 2, 2, 3).mean(axis=(1, 3))
    ormimg = make_img("black_weaver_orm", orm, "Non-Color", S // 2)
    log("textures done")
    return albedo, normal, ormimg


# ============================================================ materials
def make_materials(albedo, normal, orm):
    mat = bpy.data.materials.new("BW_Chitin")
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    out = next(n for n in nt.nodes if n.type == "OUTPUT_MATERIAL")
    ta = nt.nodes.new("ShaderNodeTexImage")
    ta.image = albedo
    ta.location = (-700, 300)
    tn = nt.nodes.new("ShaderNodeTexImage")
    tn.image = normal
    tn.location = (-700, -300)
    to = nt.nodes.new("ShaderNodeTexImage")
    to.image = orm
    to.location = (-700, 0)
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    sep.location = (-400, 0)
    nmn = nt.nodes.new("ShaderNodeNormalMap")
    nmn.location = (-400, -300)
    nt.links.new(ta.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(to.outputs["Color"], sep.inputs[0])
    nt.links.new(sep.outputs[1], bsdf.inputs["Roughness"])
    nt.links.new(sep.outputs[2], bsdf.inputs["Metallic"])
    nt.links.new(tn.outputs["Color"], nmn.inputs["Color"])
    nt.links.new(nmn.outputs["Normal"], bsdf.inputs["Normal"])
    nt.links.new(bsdf.outputs[0], out.inputs[0])
    mat.use_backface_culling = True       # closed meshes -> glTF doubleSided false

    eye = bpy.data.materials.new("BW_Eyes")
    eye.use_nodes = True
    b2 = next(n for n in eye.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    b2.inputs["Base Color"].default_value = (0.20, 0.050, 0.008, 1.0)
    b2.inputs["Roughness"].default_value = 0.06
    b2.inputs["Metallic"].default_value = 0.0
    b2.inputs["Emission Color"].default_value = (1.0, 0.40, 0.06, 1.0)
    b2.inputs["Emission Strength"].default_value = 0.45
    eye.use_backface_culling = True
    return mat, eye


# ============================================================ blender objects
def make_objects(mat, eye):
    coll = bpy.data.collections.new("BlackWeaver")
    scene.collection.children.link(coll)
    objs = []
    for p in PARTS:
        o = g2b(p.origin)
        verts = [tuple(g2b(v) - o) for v in p.V]
        faces = [f[0] for f in p.F]
        me = bpy.data.meshes.new(p.name)
        me.from_pydata(verts, [], faces)
        uvl = me.uv_layers.new(name="UVMap")
        uv = []
        for f in p.F:
            for (isl, u, v) in f[2]:
                uv.extend(resolve_uv(isl, u, v))
        assert len(uv) == 2 * len(me.loops), (p.name, len(uv), len(me.loops))
        uvl.data.foreach_set("uv", uv)
        me.materials.append(mat)
        if any(f[1] == 1 for f in p.F):
            me.materials.append(eye)
        me.polygons.foreach_set("material_index", [f[1] for f in p.F])
        me.polygons.foreach_set("use_smooth", [True] * len(p.F))
        me.update()
        ob = bpy.data.objects.new(p.name, me)
        ob.location = o
        coll.objects.link(ob)
        objs.append(ob)
    bpy.context.view_layer.update()
    return objs


# ============================================================ export + checks
def export_glb(objs, path):
    bpy.ops.object.select_all(action="DESELECT")
    for ob in objs:
        ob.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    props = {p.identifier for p in bpy.ops.export_scene.gltf.get_rna_type().properties}
    kw = dict(filepath=path, export_format="GLB", use_selection=True, export_yup=True,
              export_apply=True, export_texcoords=True, export_normals=True, export_tangents=False,
              export_materials="EXPORT", export_image_format="AUTO", export_animations=False,
              export_skins=False, export_morph=False, export_cameras=False, export_lights=False,
              export_extras=False)
    kw = {k: v for k, v in kw.items() if k in props}
    bpy.ops.export_scene.gltf(**kw)


def read_glb(path):
    raw = open(path, "rb").read()
    jlen = struct.unpack("<I", raw[12:16])[0]
    js = json.loads(raw[20:20 + jlen])
    off = 20 + jlen
    blen = struct.unpack("<I", raw[off:off + 4])[0]
    binc = raw[off + 8:off + 8 + blen]
    return js, binc


def glb_arrays(js, binc, acc_i):
    a = js["accessors"][acc_i]
    bv = js["bufferViews"][a["bufferView"]]
    comp = {5126: np.float32, 5125: np.uint32, 5123: np.uint16, 5121: np.uint8}[a["componentType"]]
    ncomp = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[a["type"]]
    start = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    arr = np.frombuffer(binc, dtype=comp, count=a["count"] * ncomp, offset=start)
    return arr.reshape(a["count"], ncomp) if ncomp > 1 else arr


def quat_mat(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def check_glb(path):
    js, binc = read_glb(path)
    rep = {"glb_bytes": os.path.getsize(path)}
    tris = 0
    world = {}
    tube = {}           # positions without the bristle spikes (identified by their UV cells)
    bx, by, bw, bh = POS["__bristle"]
    origin_err = {}
    for nd in js["nodes"]:
        if "mesh" not in nd:
            continue
        Rm = quat_mat(nd.get("rotation", [0, 0, 0, 1]))
        Tv = np.array(nd.get("translation", [0, 0, 0]))
        Sv = np.array(nd.get("scale", [1, 1, 1]))
        pts = []
        tpts = []
        for pr in js["meshes"][nd["mesh"]]["primitives"]:
            pos = glb_arrays(js, binc, pr["attributes"]["POSITION"]).astype(np.float64)
            wp = (pos * Sv) @ Rm.T + Tv
            pts.append(wp)
            uv = glb_arrays(js, binc, pr["attributes"]["TEXCOORD_0"]).astype(np.float64) * TEX
            uv[:, 1] = TEX - uv[:, 1]           # glTF v runs top-down
            spike = ((uv[:, 0] >= bx - 0.5) & (uv[:, 0] <= bx + bw + 0.5)
                     & (uv[:, 1] >= by - 0.5) & (uv[:, 1] <= by + bh + 0.5))
            tpts.append(wp[~spike])
            tris += js["accessors"][pr["indices"]]["count"] // 3
        world[nd["name"]] = np.concatenate(pts)
        tube[nd["name"]] = np.concatenate(tpts)
        if nd["name"] in RIG:
            origin_err[nd["name"]] = float(np.linalg.norm(Tv - RIG[nd["name"]]))
    rep["triangles"] = tris
    rep["materials"] = [m.get("name") for m in js.get("materials", [])]
    imgs = []
    for im in js.get("images", []):
        bv = js["bufferViews"][im["bufferView"]]
        data = binc[bv.get("byteOffset", 0):bv.get("byteOffset", 0) + bv["byteLength"]]
        wpx, hpx = struct.unpack(">II", data[16:24]) if data[:8] == b"\x89PNG\r\n\x1a\n" else (0, 0)
        imgs.append((im.get("name"), im.get("mimeType"), wpx, hpx, bv["byteLength"]))
    rep["images"] = imgs
    allp = np.concatenate(list(world.values()))
    rep["min_y"] = float(allp[:, 1].min())
    rep["bounds_min"] = [round(float(v), 4) for v in allp.min(axis=0)]
    rep["bounds_max"] = [round(float(v), 4) for v in allp.max(axis=0)]
    rep["max_origin_error_m"] = max(origin_err.values()) if origin_err else None
    # every part must enclose (bounding box, 1 cm slack) the joint it belongs to
    outside = []
    for nm, pts in world.items():
        if nm in RIG:
            lo_, hi_ = pts.min(axis=0) - 0.01, pts.max(axis=0) + 0.01
            if not (np.all(RIG[nm] >= lo_) and np.all(RIG[nm] <= hi_)):
                outside.append(nm)
    rep["joints_outside_their_part_bbox"] = outside
    rep["mesh_nodes"] = len(world)

    # leg chains: how far the mesh centreline sits from each rig bone line, and
    # whether each segment mesh spans its joint-to-joint interval.
    chains = {}
    for side in ("L", "R"):
        for n in (1, 2, 3, 4):
            J = [RIG["Leg%s%d_%s" % (side, n, s)] for s in SEGS]
            worst_line = 0.0
            worst_gap = 0.0
            per_seg = {}
            for i, s in enumerate(SEGS):
                name = "Leg%s%d_%s" % (side, n, s)
                # the GLB splits vertices along UV seams; measure unique positions
                # of the tube itself (bristle spikes excluded)
                pts = np.unique(np.round(tube[name], 6), axis=0)
                a = J[i]
                if i < 4:
                    b = J[i + 1]
                else:
                    # the tarsus curves to the foot tip: its first 30 % is checked
                    # against the joint direction (the tangent it leaves the tibia with)
                    b = J[4] + nrm(J[4] - J[3]) * 0.05
                Lb = float(np.linalg.norm(b - a))
                d = (b - a) / Lb
                proj = (pts - a) @ d
                # rings are perpendicular to the bone: vertices sharing a projection
                # (2 mm bins, >= 6 members) are one ring; its centre is the centreline
                keys = np.round(proj / 0.002).astype(np.int64)
                dev = 0.0
                for kk in np.unique(keys):
                    sel = keys == kk
                    if sel.sum() < 6:
                        continue
                    pr = float(proj[sel].mean())
                    if i == 4 and not (-0.03 < pr < 0.30 * Lb):
                        continue
                    cen = pts[sel].mean(axis=0)
                    q = cen - a
                    off_ = q - (q @ d) * d
                    dev = max(dev, float(np.linalg.norm(off_)))
                per_seg[s] = round(dev * 1000, 2)
                worst_line = max(worst_line, dev)
                if i < 4:
                    worst_gap = max(worst_gap, max(0.0, float(proj.min())), max(0.0, Lb - float(proj.max())))
                else:
                    worst_gap = max(worst_gap, max(0.0, float(proj.min())))
            tip_y = float(world["Leg%s%d_Tarsus" % (side, n)][:, 1].min())
            chains["Leg%s%d" % (side, n)] = dict(centreline_dev_mm=round(worst_line * 1000, 2),
                                                 per_segment_mm=per_seg,
                                                 coverage_gap_mm=round(worst_gap * 1000, 2),
                                                 foot_min_y_mm=round(tip_y * 1000, 2))
    rep["leg_chains"] = chains
    return rep


def uv_overlap_check(objs, res=1024):
    """Rasterise every UV triangle of every object at the atlas resolution and
    count texel centres that fall strictly inside two or more triangles (any
    island, any object).  Returns (overlapping texels, covered fraction)."""
    cover = np.zeros((res, res), dtype=np.int32)
    for ob in objs:
        me = ob.data
        uvd = np.zeros(len(me.loops) * 2)
        me.uv_layers.active.data.foreach_get("uv", uvd)
        uvd = uvd.reshape(-1, 2) * res
        for poly in me.polygons:
            ls = list(poly.loop_indices)
            for k in range(1, len(ls) - 1):
                tri = uvd[[ls[0], ls[k], ls[k + 1]]]
                x0, y0 = np.floor(tri.min(axis=0)).astype(int)
                x1, y1 = np.ceil(tri.max(axis=0)).astype(int)
                if x1 <= x0 or y1 <= y0:
                    continue
                xs = np.arange(x0, x1) + 0.5
                ys = np.arange(y0, y1) + 0.5
                X, Y = np.meshgrid(xs, ys)
                (ax_, ay_), (bx_, by_), (cx_, cy_) = tri
                den = (by_ - cy_) * (ax_ - cx_) + (cx_ - bx_) * (ay_ - cy_)
                if abs(den) < 1e-12:
                    continue
                l1 = ((by_ - cy_) * (X - cx_) + (cx_ - bx_) * (Y - cy_)) / den
                l2 = ((cy_ - ay_) * (X - cx_) + (ax_ - cx_) * (Y - cy_)) / den
                l3 = 1 - l1 - l2
                inside = (l1 > 1e-4) & (l2 > 1e-4) & (l3 > 1e-4)
                yy, xx = np.nonzero(inside)
                yy += y0
                xx += x0
                ok = (yy >= 0) & (yy < res) & (xx >= 0) & (xx < res)
                np.add.at(cover, (yy[ok], xx[ok]), 1)
    return int((cover > 1).sum()), float((cover > 0).mean())


# ============================================================ preview renders
def setup_stage():
    for ob in list(bpy.data.objects):
        if ob.get("bw_stage"):
            bpy.data.objects.remove(ob, do_unlink=True)
    world = bpy.data.worlds.get("BW_World") or bpy.data.worlds.new("BW_World")
    scene.world = world
    world.use_nodes = True
    bg = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs["Color"].default_value = (0.20, 0.205, 0.215, 1.0)
    bg.inputs["Strength"].default_value = 0.30
    me = bpy.data.meshes.new("BW_Ground")
    me.from_pydata([(-15, -15, 0), (15, -15, 0), (15, 15, 0), (-15, 15, 0)], [], [(0, 1, 2, 3)])
    g = bpy.data.objects.new("BW_Ground", me)
    g["bw_stage"] = 1
    scene.collection.objects.link(g)
    try:
        g.is_shadow_catcher = True
    except Exception:
        pass
    gm = bpy.data.materials.new("BW_GroundMat")
    gm.use_nodes = True
    gb = next(n for n in gm.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    gb.inputs["Base Color"].default_value = (0.35, 0.35, 0.35, 1.0)
    gb.inputs["Roughness"].default_value = 0.8
    me.materials.append(gm)
    lights = {}
    for name, energy, size, col in (("BW_Key", 820.0, 2.4, (1.0, 0.97, 0.93)),
                                     ("BW_Rim", 1100.0, 1.4, (0.78, 0.88, 1.0)),
                                     ("BW_Fill", 140.0, 4.0, (0.92, 0.95, 1.0))):
        ld = bpy.data.lights.new(name, "AREA")
        ld.energy = energy
        ld.size = size
        ld.color = col
        lo = bpy.data.objects.new(name, ld)
        lo["bw_stage"] = 1
        scene.collection.objects.link(lo)
        lights[name] = lo
    cd = bpy.data.cameras.new("BW_Cam")
    cam = bpy.data.objects.new("BW_Cam", cd)
    cam["bw_stage"] = 1
    scene.collection.objects.link(cam)
    scene.camera = cam
    return cam, lights


def aim(ob, target):
    d = Vector(target) - ob.location
    ob.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()


VIEWS = {
    "front": ((0.0, -1.0, 0.20), "ortho"),
    "side": ((1.0, 0.0, 0.16), "ortho"),
    "top": ((0.0, 0.0, 1.0), "ortho"),
    "three_quarter": ((0.85, -1.0, 0.72), "persp"),
}


def place_view(cam, lights, objs, view):
    dirv, mode = VIEWS[view]
    dirv = Vector(dirv).normalized()
    pts = []
    for ob in objs:
        mw = ob.matrix_world
        pts.extend([mw @ v.co for v in ob.data.vertices])
    P = np.array([tuple(p) for p in pts])
    lo, hi = P.min(axis=0), P.max(axis=0)
    ctr = Vector(((lo + hi) * 0.5).tolist())
    if view == "top":
        right, upv = Vector((-1, 0, 0)), Vector((0, -1, 0))
    else:
        fwdv = -dirv
        right = fwdv.cross(Vector((0, 0, 1))).normalized()
        upv = right.cross(fwdv).normalized()
    rel = P - np.array(ctr)
    xs = rel @ np.array(right)
    ys = rel @ np.array(upv)
    cx, cy = 0.5 * (xs.min() + xs.max()), 0.5 * (ys.min() + ys.max())
    ctr = ctr + right * float(cx) + upv * float(cy)
    span = max(xs.max() - xs.min(), ys.max() - ys.min())
    cd = cam.data
    if mode == "ortho":
        cd.type = "ORTHO"
        cd.ortho_scale = float(span) * 1.10
        cam.location = ctr + dirv * 8.0
        cd.clip_end = 40.0
    else:
        cd.type = "PERSP"
        cd.lens = 55.0
        cd.sensor_width = 36.0
        half = math.atan(18.0 / 55.0) * 0.90
        lo_d, hi_d = 1.0, 30.0
        for _ in range(40):
            dd = 0.5 * (lo_d + hi_d)
            eye_p = np.array(ctr + dirv * dd)
            fwd = -np.array(dirv)
            rel2 = P - eye_p
            depth = rel2 @ fwd
            ok = bool(np.all(depth > 0.2)) and \
                bool(np.all(np.abs(rel2 @ np.array(right)) / np.maximum(depth, 1e-3) < math.tan(half))) and \
                bool(np.all(np.abs(rel2 @ np.array(upv)) / np.maximum(depth, 1e-3) < math.tan(half)))
            if ok:
                hi_d = dd
            else:
                lo_d = dd
        cam.location = ctr + dirv * hi_d
        log("view %s: perspective distance %.2f m" % (view, hi_d))
    q = (-dirv).to_track_quat("-Z", "Y") if view != "top" else None
    if view == "top":
        cam.rotation_euler = (0.0, 0.0, math.pi)
    else:
        cam.rotation_euler = q.to_euler()
    tgt = Vector((ctr.x, ctr.y, 0.35))
    back = dirv
    lights["BW_Key"].location = tgt + (-right * 0.85 + upv * 0.55 + back * 0.65 + Vector((0, 0, 0.9))).normalized() * 4.5
    lights["BW_Rim"].location = tgt + (right * 0.75 - back * 1.0 + Vector((0, 0, 0.85))).normalized() * 4.0
    lights["BW_Fill"].location = tgt + (right * 1.0 + back * 0.8 + Vector((0, 0, 0.15))).normalized() * 5.0
    if view == "top":
        lights["BW_Key"].location = tgt + Vector((-2.2, -1.6, 3.6))
        lights["BW_Rim"].location = tgt + Vector((2.4, 2.6, 1.6))
        lights["BW_Fill"].location = tgt + Vector((2.6, -2.0, 2.2))
    for lo_ in lights.values():
        aim(lo_, tgt)


def render_views(objs, out_dir, views, res, samples):
    os.makedirs(out_dir, exist_ok=True)
    cam, lights = setup_stage()
    try:
        scene.render.engine = "CYCLES"
    except TypeError as e:
        log("cycles unavailable:", e)
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = True
    try:
        scene.cycles.denoiser = "OPENIMAGEDENOISE"
    except Exception:
        pass
    scene.render.resolution_x = res
    scene.render.resolution_y = res
    scene.render.resolution_percentage = 100
    scene.render.film_transparent = True
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    try:
        scene.view_settings.view_transform = "Standard"
        scene.view_settings.look = "None"
    except Exception:
        pass
    bgv = 0.60
    for v in views:
        place_view(cam, lights, objs, v)
        path = os.path.join(out_dir, "preview_%s.png" % v)
        scene.render.filepath = path
        t0 = time.time()
        bpy.ops.render.render(write_still=True)
        img = bpy.data.images.load(path, check_existing=False)
        px = np.empty(res * res * 4, dtype=np.float32)
        img.pixels.foreach_get(px)
        px = px.reshape(res, res, 4)
        a = px[..., 3:4]
        rgb = px[..., :3] * a + bgv * (1.0 - a)
        bpy.data.images.remove(img)
        outi = bpy.data.images.new("bw_comp", res, res, alpha=False)
        buf = np.ones((res, res, 4), dtype=np.float32)
        buf[..., :3] = rgb
        outi.pixels.foreach_set(buf.ravel())
        outi.filepath_raw = path
        outi.file_format = "PNG"
        outi.save()
        bpy.data.images.remove(outi)
        log("rendered %s in %.1fs" % (v, time.time() - t0))


# ============================================================ main
albedo, normal, orm = build_textures()
MAT, EYE = make_materials(albedo, normal, orm)
OBJS = make_objects(MAT, EYE)
clash, cover = uv_overlap_check(OBJS)
log("uv clash texels %d, atlas coverage %.1f%%" % (clash, cover * 100))
REPORT = dict(triangles_built=TRIS, uv_clash_texels=clash, atlas_coverage=round(cover, 3),
              atlas_density_px_per_m=round(DENSITY, 1), objects=len(OBJS))
if not NO_EXPORT:
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    export_glb(OBJS, OUT)
    REPORT.update(check_glb(OUT))
    log("exported", OUT, "%.2f MB" % (REPORT["glb_bytes"] / 1048576.0))
print("BW_REPORT " + json.dumps(REPORT))
if REPORT_PATH:
    with open(REPORT_PATH, "w", encoding="utf-8") as fh:
        json.dump(REPORT, fh, indent=1)
if RENDER_DIR:
    render_views(OBJS, RENDER_DIR, [v for v in VIEWS_ARG.split(",") if v], RENDER_RES, RENDER_SAMPLES)
elif _arg("--stage"):
    _cam, _lights = setup_stage()
    place_view(_cam, _lights, OBJS, _arg("--stage"))
    try:
        scene.render.engine = "CYCLES"
    except TypeError:
        pass
    scene.cycles.samples = 32
    scene.render.resolution_x = scene.render.resolution_y = 1024
    scene.render.film_transparent = False
log("done")
