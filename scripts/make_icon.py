#!/usr/bin/env python3
"""Génère l'icône de l'app (1024×1024, sans canal alpha) : un objectif stylisé."""
import math
import sys

import numpy as np
from PIL import Image

N = 1024
y, x = np.mgrid[0:N, 0:N].astype(np.float32)
cx, cy = N / 2, N / 2
dx, dy = (x - cx) / N, (y - cy) / N
r = np.sqrt(dx * dx + dy * dy)
ang = np.arctan2(dy, dx)

# Fond : dégradé chaud très sombre
top = np.array([0.10, 0.07, 0.06])
bottom = np.array([0.02, 0.02, 0.03])
t = (y / N)[..., None]
img = top * (1 - t) + bottom * t

def ring(r0, width, color, strength=1.0):
    global img
    m = np.clip(1 - np.abs(r - r0) / width, 0, 1) ** 1.5 * strength
    img = img * (1 - m[..., None]) + np.array(color) * m[..., None]

# Bague de l'objectif
body = (r < 0.40)[..., None]
metal = 0.16 + 0.05 * np.cos(ang * 2 + 0.6)[..., None]
img = np.where(body, np.concatenate([metal, metal, metal * 1.05], axis=-1), img)
ring(0.40, 0.006, [0.55, 0.52, 0.50])
ring(0.33, 0.004, [0.35, 0.33, 0.32])

# Verre : dégradé violet/ambre façon traitement anti-reflet
glass = r < 0.31
g = np.clip(r / 0.31, 0, 1)
glass_col = np.stack([
    0.05 + 0.30 * (1 - g) * (0.5 + 0.5 * np.cos(ang - 2.2)),
    0.03 + 0.10 * (1 - g),
    0.10 + 0.35 * g * (0.5 + 0.5 * np.cos(ang + 1.0)),
], axis=-1)
img = np.where(glass[..., None], glass_col, img)

# Diaphragme hexagonal
hexr = 0.13 / np.cos(((ang + math.pi / 6) % (math.pi / 3)) - math.pi / 6)
iris = r < hexr
img = np.where(iris[..., None], np.array([0.01, 0.01, 0.015]), img)

# Reflets chauds (lumière : « Lumos »)
def glow(px, py, rad, color, k):
    global img
    d = np.sqrt((x / N - px) ** 2 + (y / N - py) ** 2)
    m = np.exp(-(d / rad) ** 2) * k
    img = img + np.array(color) * m[..., None]

glow(0.41, 0.40, 0.055, [1.0, 0.72, 0.32], 1.0)
glow(0.41, 0.40, 0.012, [1.0, 0.95, 0.85], 1.2)
glow(0.585, 0.60, 0.03, [0.55, 0.35, 1.0], 0.45)
glow(0.5, 0.5, 0.45, [1.0, 0.55, 0.25], 0.06)

img = np.clip(img, 0, 1) ** (1 / 1.1)
out = Image.fromarray((img * 255 + 0.5).astype(np.uint8), "RGB")
out.save(sys.argv[1] if len(sys.argv) > 1 else "AppIcon.png")
