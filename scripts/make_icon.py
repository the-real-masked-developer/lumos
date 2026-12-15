#!/usr/bin/env python3
"""Génère l'icône de l'app (1024×1024, sans canal alpha).

Fond papier crème, bague d'objectif graphite, diaphragme à six lamelles
et ouverture ambrée lumineuse. Rendu suréchantillonné ×3 pour l'anticrénelage.
"""
import math
import sys

import numpy as np
from PIL import Image

SS = 3
N = 1024 * SS
y, x = np.mgrid[0:N, 0:N].astype(np.float32)
u = (x + 0.5) / N - 0.5
v = (y + 0.5) / N - 0.5
r = np.sqrt(u * u + v * v)
AA = 1.0 / N


def coverage(signed_distance):
    return np.clip(0.5 - signed_distance / AA, 0, 1)


def mix(a, b, t):
    return a * (1 - t[..., None]) + b * t[..., None]


def segment_distance(ax, ay, bx, by):
    px, py = u - ax, v - ay
    dx, dy = bx - ax, by - ay
    t = np.clip((px * dx + py * dy) / (dx * dx + dy * dy), 0, 1)
    return np.sqrt((px - t * dx) ** 2 + (py - t * dy) ** 2)


def blade_edges(n, r_in, r_out, rot):
    """Prolongement de chaque côté du polygone d'ouverture jusqu'à la bague."""
    edges = []
    for k in range(n):
        a0 = rot + 2 * math.pi * k / n
        a1 = rot + 2 * math.pi * (k + 1) / n
        p0 = (r_in * math.cos(a0), r_in * math.sin(a0))
        p1 = (r_in * math.cos(a1), r_in * math.sin(a1))
        d = (p1[0] - p0[0], p1[1] - p0[1])
        length = math.hypot(*d)
        d = (d[0] / length, d[1] / length)
        b = p1[0] * d[0] + p1[1] * d[1]
        c = p1[0] ** 2 + p1[1] ** 2 - r_out ** 2
        t = -b + math.sqrt(b * b - c)
        edges.append((p0[0], p0[1], p1[0] + d[0] * t, p1[1] + d[1] * t))
    return edges


def polygon_distance(n, radius, rot):
    angle = np.arctan2(v, u) - rot
    sector = 2 * math.pi / n
    a = (angle % sector) - sector / 2
    return r * np.cos(a) - radius * math.cos(math.pi / n)


t = np.clip(v + 0.5, 0, 1)
img = mix(np.array([0.985, 0.972, 0.948]), np.array([0.93, 0.905, 0.865]), t)
graphite = np.array([0.15, 0.15, 0.16])

glow = np.exp(-(r / 0.20) ** 2) * 0.35
img = img + glow[..., None] * (np.array([1.0, 0.62, 0.22]) - img) * 0.55

img = mix(img, graphite, coverage(np.abs(r - 0.335) - 0.021))

rot = -math.pi / 2 + 0.26
aperture = polygon_distance(6, 0.125, rot)
radial = np.clip(r / 0.125, 0, 1) ** 1.3
amber = mix(np.array([1.0, 0.95, 0.80]), np.array([1.0, 0.60, 0.20]), radial)
img = mix(img, amber, coverage(aperture))

blades = np.zeros_like(u)
for edge in blade_edges(6, 0.125, 0.316, rot):
    blades = np.maximum(blades, coverage(segment_distance(*edge) - 0.0058))
blades *= coverage(r - 0.316) * (aperture > -0.003)
img = mix(img, graphite, blades)

out = Image.fromarray((np.clip(img, 0, 1) * 255 + 0.5).astype(np.uint8), "RGB").resize((1024, 1024), Image.LANCZOS)
out.save(sys.argv[1] if len(sys.argv) > 1 else "AppIcon.png")
