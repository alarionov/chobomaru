"""Reference vectors for ChoboOcrGeom's tests, computed by the Python reference itself
(eval/experiments/ocr-orientation: orient.geom and orient.stepa._crop_box; that reference is not in this
repository). Invented quads only: no image, no model, no receipt data.

  cd <reference checkout>/eval/experiments/ocr-orientation && PYTHONPATH=. python <this file> <out geom-ref.json>
"""

from __future__ import annotations

import json
import math
import random
import sys

import numpy as np

from orient import geom
from orient.stepa import THRESH, _crop_box


def order_quad(pts):
    """PaddleOCR get_mini_boxes order (TL, TR, BR, BL), as the Swift orderQuad."""
    p = sorted(enumerate(pts), key=lambda t: (t[1][0], t[0]))
    l0, l1 = (p[0][1], p[1][1]) if p[0][1][1] <= p[1][1][1] else (p[1][1], p[0][1])
    r0, r1 = (p[2][1], p[3][1]) if p[2][1][1] <= p[3][1][1] else (p[3][1], p[2][1])
    return [l0, r0, r1, l1]


def receipt_quads(rng, w, h, deg, n_long, n_short, noise=1.0):
    """Invented text boxes of an upright receipt w x h, then turned counter-clockwise by deg about the centre
    onto an expanded canvas (as a tilted photo): (quads as 4 points, canvas w, h)."""
    rects = []
    y = 40
    for _ in range(n_long):
        lh = rng.uniform(18, 40)
        x0 = rng.uniform(20, w * 0.3)
        x1 = rng.uniform(x0 + 3 * lh + 20, w - 20)
        rects.append((x0, y, x1, y + lh))
        y += lh + rng.uniform(6, 20)
    for _ in range(n_short):
        s = rng.uniform(15, 35)
        x0, y0 = rng.uniform(20, w - 60), rng.uniform(20, h - 60)
        rects.append((x0, y0, x0 + s * rng.uniform(0.8, 2.0), y0 + s))
    r = math.radians(deg)
    a, b = math.cos(r), math.sin(r)
    cw = int(math.ceil(h * abs(b) + w * abs(a)))
    ch = int(math.ceil(h * abs(a) + w * abs(b)))
    cx, cy = w / 2, h / 2

    def rot(x, y):  # cv2 rotation by deg CCW (y down), expanded canvas
        dx, dy = x - cx, y - cy
        return (a * dx + b * dy + cw / 2 + rng.uniform(-noise, noise), -b * dx + a * dy + ch / 2 + rng.uniform(-noise, noise))

    quads = []
    for x0, y0, x1, y1 in rects:
        quads.append(order_quad([rot(x0, y0), rot(x1, y0), rot(x1, y1), rot(x0, y1)]))
    return quads, cw, ch


def crop_rect(quads, m, nw, nh):
    """_crop_box on a canvas whose pixels hold their own (y, x): the reference crop as numbers."""
    idx = np.stack(np.indices((nh, nw)), axis=-1).astype(np.int32)
    c = _crop_box(idx, quads, m)
    if c.size == 0:
        return None
    y0, x0 = int(c[0, 0, 0]), int(c[0, 0, 1])
    return [x0, y0, x0 + c.shape[1], y0 + c.shape[0]]


def case(name, quads, w, h):
    # float32 values (the Swift detector's quads are Float): both sides see the very same numbers
    qs = [[[float(np.float32(x)), float(np.float32(y))] for x, y in q] for q in quads]
    deg, n = geom.line_axis_deg(qs)
    out = {"name": name, "w": w, "h": h, "quads": qs, "axis_deg": deg, "long_boxes": n,
           "skew_nearest": geom.skew_from_nearest_axis(deg), "straighten": abs(deg) > THRESH}
    if abs(deg) > THRESH and qs:
        _, m = geom.rotate_expand_m(np.zeros((h, w, 3), np.uint8), deg)
        if m is None:
            out["quarter_turn"] = True
        else:
            nh, nw = geom.rotate_expand(np.zeros((h, w, 1), np.uint8), deg).shape[:2]
            hs = sorted(min(np.hypot(*np.subtract(q[1], q[0])), np.hypot(*np.subtract(q[3], q[0]))) for q in qs)
            out.update({"matrix": m.flatten().tolist(), "canvas": [nw, nh], "margin": float(3 * hs[len(hs) // 2]),
                        "crop": crop_rect(qs, m, nw, nh)})
    return out


def main():
    rng = random.Random(20261213)
    cases = []
    for deg in (-89.0, -75.0, -60.0, -35.0, -20.0, -8.0, -5.5, -3.0, 0.0, 2.0, 4.0, 5.2, 12.0, 35.0, 44.0, 46.0,
                60.0, 75.0, 88.0):
        w, h = rng.choice([(600, 1400), (900, 2000), (1200, 3000)])
        q, cw, ch = receipt_quads(rng, w, h, deg, n_long=rng.randint(8, 30), n_short=rng.randint(0, 10))
        cases.append(case(f"tilt{deg:+g}", q, cw, ch))
    # only short boxes: falls back to all boxes
    q, cw, ch = receipt_quads(rng, 800, 1200, 25.0, n_long=0, n_short=12)
    cases.append(case("short-only", q, cw, ch))
    # near-vertical lines on both sides of +-90 (wrap)
    for d in ((89, -89, 88, 90), (-88, 89.5, -89.5)):
        qs = []
        for i, a in enumerate(d):
            r = math.radians(a)
            x, y = 300 + 40 * i, 200
            L = 400
            p0 = (x, y)
            p1 = (x + L * math.cos(r), y + L * math.sin(r))
            nx, ny = -math.sin(r) * 30, math.cos(r) * 30
            qs.append(order_quad([p0, p1, (p1[0] + nx, p1[1] + ny), (p0[0] + nx, p0[1] + ny)]))
        cases.append(case(f"wrap{d}", qs, 1000, 1000))
    misc = {
        "skew_from_nearest_axis": [[x, geom.skew_from_nearest_axis(x)] for x in (93, -178, 45, -45, 0, 135, -91.5)],
        "axial_median_deg": [[list(d), math.degrees(geom.axial_median([math.radians(x) for x in d]))]
                             for d in ((89, -89, 88, 90), (10, 12, 14), (-3, 1, 2, 7), (30,), ())],
        "rot90_points": [[[10, 20], k, 100, 50, list(geom.rot90_points([(10, 20)], k, 100, 50)[0])] for k in range(4)],
        "rotate_expand": [[w, h, d, list(geom.rotate_expand_m(np.zeros((h, w, 1), np.uint8), d)[1].flatten()),
                           list(geom.rotate_expand(np.zeros((h, w, 1), np.uint8), d).shape[:2])]
                          for w, h, d in ((200, 100, 30.0), (3024, 4032, -35.0), (1000, 1600, 7.5), (640, 480, -82.0))],
    }
    json.dump({"source": "orient.geom + orient.stepa._crop_box (eval/experiments/ocr-orientation)", "thresh": THRESH,
               "cases": cases, "misc": misc}, open(sys.argv[1], "w"), indent=1)
    print(f"{len(cases)} cases; straighten: {sum(c['straighten'] for c in cases)}")


if __name__ == "__main__":
    main()
