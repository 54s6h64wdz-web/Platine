"""Icône Platine : CD irisé centré, étiquette lime, aura arc-en-ciel derrière, grain."""
import numpy as np
from PIL import Image, ImageFilter
import sys

S = 1024
y, x = np.mgrid[0:S, 0:S].astype(np.float32) + 0.5
cx = cy = S / 2
dx, dy = x - cx, y - cy
rr = np.hypot(dx, dy)
R = 0.37 * S

def hexc(h):
    return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], np.float32) / 255

def interp(stops, t):
    """stops: [(pos 0..1, rgb)] ; t: tableau 0..1"""
    pos = np.array([p for p, _ in stops], np.float32)
    out = np.zeros(t.shape + (3,), np.float32)
    for c in range(3):
        out[..., c] = np.interp(t, pos, [col[c] for _, col in stops])
    return out

# --- fond : #121212 + aura (deux halos arc-en-ciel autour du disque, en haut et en bas)
bg = np.ones((S, S, 3), np.float32) * hexc('121212')
def halo(cx0, cy0, rad, alpha):
    d = np.hypot(x - cx0, y - cy0) / rad
    band = interp([(0, hexc('bfeaf5')), (0.22, hexc('8f8cf0')), (0.42, hexc('e0604c')), (0.62, hexc('4f9a44')),
                   (0.80, hexc('6a5fe0')), (1.0, hexc('121212'))], np.clip(d, 0, 1))
    a = np.clip(1 - d, 0, 1) ** 0.6 * alpha
    return band, a[..., None]
for (hx, hy, hr, ha) in [(S * 0.5, -S * 0.08, S * 0.95, 0.95), (S * 0.5, S * 1.15, S * 0.7, 0.35)]:
    band, a = halo(hx, hy, hr, ha)
    bg = bg * (1 - a) + band * a

# --- ombre portée
sh = Image.fromarray((np.clip(1 - np.clip((rr - R) / 2, 0, 1), 0, 1) * 255).astype(np.uint8))
sh = sh.transform(sh.size, Image.AFFINE, (1, 0, 0, 0, 1, -28)).filter(ImageFilter.GaussianBlur(38))
sha = np.asarray(sh, np.float32)[..., None] / 255 * 0.6
img = bg * (1 - sha)

# --- disque : conique « from 25deg » (CSS : 0° en haut, sens horaire), répété tous les 180°
ang = (np.degrees(np.arctan2(dx, -dy)) - 25) % 360
base_stops = [(0, 'c9cdd5'), (16, 'c9a8ff'), (28, '7fe3ff'), (38, '9cf5a0'), (48, 'fff08a'), (60, 'ff9ccc'),
              (78, 'cdd0d8'), (128, 'eceef2'), (180, 'c9cdd5')]
disc = interp([(p / 180, hexc(h)) for p, h in base_stops], (ang % 180) / 180)
# bande irisée (from 115deg)
ang2 = ((np.degrees(np.arctan2(dx, -dy)) - 115) % 360) / 360
def bandA(t):
    return np.interp(t, [0, .10, .13, .16, .19, .23, .60, .63, .66, .69, .73, 1],
                     [0, 0, .3, .3, .3, 0, 0, .24, .24, .24, 0, 0])
bcol = interp([(0, hexc('ff78dc')), (.13, hexc('ff78dc')), (.16, hexc('78e6ff')), (.19, hexc('fff08c')),
               (.5, hexc('ff78dc')), (.63, hexc('ff78dc')), (.66, hexc('78e6ff')), (.69, hexc('fff08c')), (1, hexc('fff08c'))], ang2)
ba = bandA(ang2)[..., None]
disc = disc * (1 - ba) + bcol * ba
# sillons fins
gro = (np.floor(rr / 2) % 2 == 0)
disc = np.where(gro[..., None], disc * (1 - .07) + .07, disc * (1 - .035))
# reflet diagonal (140deg)
u = (dx * 0.643 + dy * 0.766) / (S * 0.74 * 1.409) + 0.5
la = np.interp(u, [0, .36, .64, 1], [.42, 0, 0, .16])[..., None]
disc = disc * (1 - la) + la
# étiquette lime + moyeu + trou
lab = rr < R * 0.36
disc[lab] = hexc('d4ef6f')
hub = rr < R * 0.165
disc[hub] = hexc('c3c7cf')
ring = (rr > R * 0.163) & (rr < R * 0.175)
disc[ring] = hexc('8f94a3')

aa_out = np.clip(R - rr + 0.5, 0, 1)[..., None]
img = img * (1 - aa_out) + disc * aa_out
hole = np.clip(R * 0.075 - rr + 0.5, 0, 1)[..., None]
img = img * (1 - hole) + hexc('121212') * hole

# --- grain
rng = np.random.default_rng(7)
n = rng.normal(0, 1, (S, S, 1)).astype(np.float32) * 0.025
img = np.clip(img + n, 0, 1)

Image.fromarray((img * 255).astype(np.uint8), 'RGB').save(sys.argv[1])
