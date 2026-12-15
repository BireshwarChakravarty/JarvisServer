# Regenerate with: python3 scripts/make_icon.py App   (needs pillow and numpy)
# Draws JARVIS's app icon: his light (a glowing plasma core) inside a fine instrument ring, on the
# deep ink of the Arc Reactor theme, in the macOS icon shape. Writes PNGs and an .icns.
import sys, struct, io, math
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

S = 1024
SS = 2                      # supersampling
N = S * SS

def squircle_mask(n):
    # the macOS icon body: 824/1024 of the canvas, continuous-corner rounded square
    body = 824 / 1024 * n; off = (n - body) / 2; r = body / 2
    y, x = np.mgrid[0:n, 0:n].astype(np.float64) + 0.5
    u = np.abs(x - n / 2) / r; v = np.abs(y - n / 2) / r
    p = 5.0
    d = (u ** p + v ** p) ** (1 / p)
    aa = 1.5 / r
    return np.clip((1 - d) / aa + 0.5, 0, 1)

y, x = np.mgrid[0:N, 0:N].astype(np.float64) + 0.5
cx = cy = N / 2
dx = (x - cx) / (N / 2); dy = (y - cy) / (N / 2)
rr = np.sqrt(dx * dx + dy * dy)

ink = np.array([7, 11, 16], float) / 255
surface = np.array([16, 28, 40], float) / 255
him = np.array([143, 236, 255], float) / 255
deep = np.array([40, 120, 200], float) / 255

# background: ink with a soft vertical lift and a cyan wash around the core
t = np.clip((dy + 1) / 2, 0, 1)[..., None]
img = surface * (1 - t) + ink * t
wash = np.exp(-(rr / 0.55) ** 2)[..., None]
img = img + him * 0.16 * wash

# the core: a ball of plasma, brightest at its heart, with a lit rim and slow swirls
R = 0.25
rng = np.random.default_rng(7)
def noise(scale, seed):
    g = np.random.default_rng(seed).random((scale + 1, scale + 1))
    gi = Image.fromarray((g * 255).astype(np.uint8), "L").resize((N, N), Image.BICUBIC)
    return np.asarray(gi, float) / 255
swirl = 0.55 * noise(6, 1) + 0.3 * noise(13, 2) + 0.15 * noise(29, 3)
q = np.clip(rr / R, 0, 1)
inside = (rr < R)
heart = np.exp(-(rr / (R * 0.45)) ** 2)
limb = np.clip((q - 0.6) / 0.4, 0, 1) ** 2.2
energy = np.clip(0.25 + 0.55 * heart + 0.45 * limb + 0.35 * (swirl - 0.5) * (1 - heart), 0, 1.2)
col = deep[None, None, :] * (1 - energy[..., None]) + him[None, None, :] * energy[..., None]
col = col + np.array([1, 1, 1]) * (heart ** 3)[..., None] * 0.55
aa = np.clip((R - rr) / (1.5 / N * 2) + 0.5, 0, 1)[..., None]
halo = (np.exp(-((rr - R).clip(0) / 0.07) ** 1.3) * 0.65 + np.exp(-((rr - R).clip(0) / 0.22)) * 0.25)[..., None] * him
img = img * (1 - aa) + col * aa + halo * (1 - aa)
img = np.clip(img, 0, 1)

im = Image.fromarray((img * 255).astype(np.uint8), "RGB").convert("RGBA")
# the instrument ring: a hairline circle, twelve marks, and arcs of light, on their own layer
lines = Image.new("RGBA", im.size, (0, 0, 0, 0))
d = ImageDraw.Draw(lines)
ring = 0.305 * N
d.ellipse([cx - ring, cy - ring, cx + ring, cy + ring], outline=(143, 236, 255, 60), width=int(2.5 * SS))
for k in range(12):
    a = math.radians(k * 30 - 90)
    big = k % 3 == 0
    r1, r2 = ring - (22 if big else 12) * SS, ring
    d.line([cx + r1 * math.cos(a), cy + r1 * math.sin(a), cx + r2 * math.cos(a), cy + r2 * math.sin(a)],
           fill=(143, 236, 255, 210 if big else 110), width=int((5 if big else 3) * SS))
im = Image.alpha_composite(im, lines)
arc_r = ring + 26 * SS
glow_layer = Image.new("RGBA", im.size, (0, 0, 0, 0))
gd = ImageDraw.Draw(glow_layer)
gd.arc([cx - arc_r, cy - arc_r, cx + arc_r, cy + arc_r], start=-158, end=-22, fill=(143, 236, 255, 255), width=int(9 * SS))
gd.arc([cx - arc_r, cy - arc_r, cx + arc_r, cy + arc_r], start=28, end=62, fill=(255, 196, 108, 255), width=int(9 * SS))
blur = glow_layer.filter(ImageFilter.GaussianBlur(16 * SS))
im = Image.alpha_composite(im, blur)
im = Image.alpha_composite(im, blur)
im = Image.alpha_composite(im, glow_layer)

# the shape
mask = Image.fromarray((squircle_mask(N) * 255).astype(np.uint8), "L")
out = Image.new("RGBA", (N, N), (0, 0, 0, 0))
out.paste(im, (0, 0), mask)
# a faint top highlight on the edge, like glass
rim = Image.new("RGBA", (N, N), (0, 0, 0, 0))
m2 = squircle_mask(N)
inner = np.roll(m2, int(4 * SS), axis=0)
edge_m = np.clip(m2 - inner, 0, 1) * np.clip(1 - (y / N) * 1.6, 0, 1)
rim_arr = np.zeros((N, N, 4), np.uint8); rim_arr[..., :3] = 255; rim_arr[..., 3] = (edge_m * 90).astype(np.uint8)
out = Image.alpha_composite(out, Image.fromarray(rim_arr, "RGBA"))
out = out.resize((S, S), Image.LANCZOS)
dest = sys.argv[1] if len(sys.argv) > 1 else "App"
out.save(f"{dest}/icon-1024.png")

# .icns: PNG entries
entries = [("ic10", 1024), ("ic09", 512), ("ic08", 256), ("ic07", 128), ("ic14", 512), ("ic13", 256), ("ic12", 64), ("ic11", 32)]
blobs = b""
for code, size in entries:
    buf = io.BytesIO(); out.resize((size, size), Image.LANCZOS).save(buf, "PNG"); data = buf.getvalue()
    blobs += code.encode() + struct.pack(">I", len(data) + 8) + data
with open(f"{dest}/AppIcon.icns", "wb") as f:
    f.write(b"icns" + struct.pack(">I", len(blobs) + 8) + blobs)
print("ok")
