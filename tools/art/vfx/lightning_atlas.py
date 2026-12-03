"""Bakes the lightning atlas: game/assets/vfx/tex/lightning_atlas.png.

Eight bolts of lightning, one per row (512 x 128 each, the bolt running
along x from the left edge to the right, both ends pinned on the row's
centre line), drawn the way a strike looks: a main channel kinked at every
scale by midpoint displacement, branches forking off it forward at an angle
(and twigs off those), each thinner than what it grew from and tapering to
nothing at its tip.

The rows are data, not pictures (lightning.gdshader draws them):
  R  distance to the nearest channel in units of that channel's own
     half-thickness, / 8 (so 0.125 is the edge of a full-width core): the
     shader cuts the core out of it at any width, crisp at any range;
  G  sqrt of the glow round the channels (two blurs of their cores), 1 at
     the main channel's centre;
  B  when the strike's leader reaches that point (0 at the start, 1 at the
     end of the main channel; a branch starts at its root's time and runs on
     at the same speed), for the strike drawing itself across;
  A  how bright the nearest channel is (1 main, less down the branches).

Usage: python tools/art/vfx/lightning_atlas.py [--seed N] [--preview PATH]
Re-running with the same seed gives the same atlas.
"""

import argparse
import math
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter

ROW_W = 512
ROW_H = 128
ROWS = 8
# the main channel's core half-thickness (px), and how far the main channel
# may wander off the centre line / a branch off it (px)
MAIN_HALF = 1.7
MAIN_WANDER = 24.0
BRANCH_LIMIT = 52.0
DN_RANGE = 8.0

OUT = Path(__file__).resolve().parents[3] / "game" / "assets" / "vfx" / "tex" / "lightning_atlas.png"


def displace(a, b, rough, rng, min_len=3.0):
    """Midpoint displacement from a to b: a jagged polyline (N x 2).

    `rough` is a list of how far (x the segment's length) a midpoint may move
    at each level of subdivision, the last repeating: gentle at the top so the
    channel keeps its heading, strongest in the middle levels where a strike's
    sharp kinks are, calmer at the finest so it reads as one channel.
    """
    a = np.asarray(a, float)
    b = np.asarray(b, float)
    # midpoints move square to the whole channel's way, never along it, so
    # the channel always runs on towards its end and never doubles back
    way = (b - a) / max(float(np.hypot(*(b - a))), 1e-6)
    perp = np.array([-way[1], way[0]])
    pts = [a, b]
    level = 0
    while True:
        r = rough[min(level, len(rough) - 1)]
        out = [pts[0]]
        longest = 0.0
        for p, q in zip(pts[:-1], pts[1:]):
            length = float((q - p) @ way)
            longest = max(longest, length)
            if length > min_len:
                mid = (p + q) * 0.5 + perp * rng.normal() * r * length
                out.append(mid)
            out.append(q)
        pts = out
        level += 1
        if longest <= min_len * 2.0:
            break
    return np.array(pts)


def arc_length(poly):
    seg = np.hypot(*(poly[1:] - poly[:-1]).T)
    return np.concatenate([[0.0], np.cumsum(seg)])


def smooth_noise(n, rng, scale):
    """n values of a smooth random walk around 0 (amplitude ~1)."""
    knots = rng.normal(size=int(n / scale) + 3)
    x = np.arange(n) / scale
    i = np.floor(x).astype(int)
    f = x - i
    f = f * f * (3 - 2 * f)
    return knots[i] * (1 - f) + knots[i + 1] * f


class Channel:
    def __init__(self, poly, half, bright, arrive):
        self.poly = poly          # N x 2 (x along, y across from the centre line)
        self.half = half          # N half-thickness (px)
        self.bright = bright      # N brightness
        self.arrive = arrive      # N leader time (0..1+)


def make_bolt(rng):
    channels = []
    main = displace((0.0, 0.0), (ROW_W, 0.0), [0.1, 0.14, 0.3, 0.34, 0.3, 0.2], rng, min_len=3.5)
    # keep the main channel within its band: squeeze its wander if it strays
    peak = np.abs(main[:, 1]).max()
    if peak > MAIN_WANDER:
        main[:, 1] *= MAIN_WANDER / peak
    s = arc_length(main)
    total = s[-1]
    wobble = smooth_noise(len(main), rng, 9.0)
    half = MAIN_HALF * np.clip(1.0 + 0.18 * wobble, 0.75, 1.3)
    channels.append(Channel(main, half, np.ones(len(main)), s / total))

    def grow(parent, depth):
        poly, phalf, parr = parent.poly, parent.half, parent.arrive
        ps = arc_length(poly)
        plen = ps[-1]
        # branches fork every ~45 px on the main channel, sparser on branches
        spacing = 58.0 if depth == 0 else 95.0
        at = rng.uniform(0.5, 1.5) * spacing
        while at < plen * (0.9 if depth == 0 else 0.75):
            k = int(np.searchsorted(ps, at))
            k = min(max(k, 1), len(poly) - 2)
            if depth == 0 and at < plen * 0.05:
                at += spacing
                continue
            root = poly[k]
            # the parent's heading round here, forward
            ahead = poly[min(k + 4, len(poly) - 1)] - poly[max(k - 4, 0)]
            heading = math.atan2(ahead[1], ahead[0])
            side = 1.0 if rng.random() < 0.5 else -1.0
            # a branch leaves towards open space more often than not
            if abs(root[1]) > 10.0 and rng.random() < 0.7:
                side = -math.copysign(1.0, root[1])
            angle = heading + side * math.radians(rng.uniform(16.0, 48.0))
            length = rng.uniform(0.08, 0.26) * ROW_W * (0.4 if depth > 0 else 1.0)
            tip = root + np.array([math.cos(angle), math.sin(angle)]) * length
            poly_b = displace(root, tip, [0.16, 0.3, 0.3, 0.2], rng, min_len=3.0)
            # cut it where it would leave the row's band
            out = np.nonzero(np.abs(poly_b[:, 1]) > BRANCH_LIMIT)[0]
            if len(out):
                poly_b = poly_b[: max(out[0], 2)]
            if len(poly_b) >= 3:
                bs = arc_length(poly_b)
                f = bs / max(bs[-1], 1e-6)
                start_half = phalf[k] * rng.uniform(0.45, 0.62)
                half_b = start_half * np.maximum(1.0 - f ** 0.8, 0.0) + 0.06
                bright_b = (0.78 if depth == 0 else 0.6) * (1.0 - 0.45 * f)
                arrive_b = parr[k] + bs / total
                child = Channel(poly_b, half_b, bright_b, arrive_b)
                channels.append(child)
                if depth < 1:
                    grow(child, depth + 1)
            at += rng.uniform(0.6, 1.5) * spacing

    grow(channels[0], 0)
    return channels


def rasterise(channels):
    """The four planes of one row (H x W floats)."""
    ys, xs = np.mgrid[0:ROW_H, 0:ROW_W].astype(np.float64)
    px = xs + 0.5
    py = ys + 0.5 - ROW_H * 0.5
    best = np.full((ROW_H, ROW_W), np.inf)
    bright = np.zeros((ROW_H, ROW_W))
    arrive = np.ones((ROW_H, ROW_W))
    for ch in channels:
        p, h, b, a = ch.poly, ch.half, ch.bright, ch.arrive
        for i in range(len(p) - 1):
            p0, p1 = p[i], p[i + 1]
            reach = DN_RANGE * max(h[i], h[i + 1]) + 2.0
            x0 = int(max(min(p0[0], p1[0]) - reach, 0))
            x1 = int(min(max(p0[0], p1[0]) + reach + 1, ROW_W))
            y0 = int(max(min(p0[1], p1[1]) + ROW_H * 0.5 - reach, 0))
            y1 = int(min(max(p0[1], p1[1]) + ROW_H * 0.5 + reach + 1, ROW_H))
            if x1 <= x0 or y1 <= y0:
                continue
            qx = px[y0:y1, x0:x1]
            qy = py[y0:y1, x0:x1]
            d = p1 - p0
            dd = max(float(d @ d), 1e-9)
            t = np.clip(((qx - p0[0]) * d[0] + (qy - p0[1]) * d[1]) / dd, 0.0, 1.0)
            dist = np.hypot(qx - (p0[0] + t * d[0]), qy - (p0[1] + t * d[1]))
            dn = dist / (h[i] + (h[i + 1] - h[i]) * t)
            region = best[y0:y1, x0:x1]
            take = dn < region
            region[take] = dn[take]
            bright[y0:y1, x0:x1][take] = (b[i] + (b[i + 1] - b[i]) * t)[take]
            arrive[y0:y1, x0:x1][take] = (a[i] + (a[i + 1] - a[i]) * t)[take]
    dn = np.minimum(best, DN_RANGE)
    # the glow: what lights up round the cores, a tight blur and a wide one
    core = np.clip(1.25 - dn, 0.0, 1.0) * bright
    glow = 0.6 * gaussian_filter(core, 2.2) + 0.4 * gaussian_filter(core, 6.5)
    return dn, glow, arrive, bright


def bake(seed):
    rng = np.random.default_rng(seed)
    planes = []
    for _ in range(ROWS):
        channels = make_bolt(rng)
        dn, glow, arrive, bright = rasterise(channels)
        # 1 at the main channel's centre
        main = channels[0].poly
        cx = np.clip(main[:, 0].astype(int), 0, ROW_W - 1)
        cy = np.clip((main[:, 1] + ROW_H * 0.5).astype(int), 0, ROW_H - 1)
        glow = glow / max(float(np.median(glow[cy, cx])), 1e-6)
        planes.append((dn, glow, arrive, bright))
    atlas = np.zeros((ROW_H * ROWS, ROW_W, 4))
    for r, (dn, glow, arrive, bright) in enumerate(planes):
        rows = slice(r * ROW_H, (r + 1) * ROW_H)
        atlas[rows, :, 0] = dn / DN_RANGE
        atlas[rows, :, 1] = np.sqrt(np.clip(glow, 0.0, 1.0))
        atlas[rows, :, 2] = np.clip(arrive, 0.0, 1.0)
        atlas[rows, :, 3] = bright
    return atlas


def preview(atlas, path):
    """How the shader will draw it: over dark and over bright ground."""
    dn = atlas[..., 0] * DN_RANGE
    glow = atlas[..., 1] ** 2
    bright = atlas[..., 3]
    core = np.clip(1.0 - (dn - 1.0) / 0.6, 0.0, 1.0) * bright
    crimson = np.array([1.0, 0.13, 0.09])
    pink = np.array([1.0, 0.55, 0.5])
    hot = np.array([1.0, 0.97, 0.96])
    mix = np.clip((glow - 0.6) / 0.4, 0.0, 1.0)[..., None]
    light = (crimson * (1 - mix) + pink * mix) * glow[..., None] * 1.5 + hot * core[..., None] * 2.2
    alpha = np.clip(core * 0.95 + glow * 0.85, 0.0, 1.0)[..., None]
    tiles = []
    for ground in (np.array([0.06, 0.07, 0.08]), np.array([0.42, 0.55, 0.32])):
        tiles.append(np.clip(light + ground * (1 - alpha), 0.0, 1.0))
    img = np.concatenate(tiles, axis=1)
    Image.fromarray((img ** (1 / 1.0) * 255).astype(np.uint8)).save(path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--out", default=str(OUT))
    ap.add_argument("--preview", default="")
    args = ap.parse_args()
    atlas = bake(args.seed)
    Image.fromarray(np.round(np.clip(atlas, 0.0, 1.0) * 255).astype(np.uint8), "RGBA").save(args.out)
    print("wrote", args.out, atlas.shape)
    if args.preview:
        preview(atlas, args.preview)
        print("preview", args.preview)


if __name__ == "__main__":
    main()
