"""Draws every test picture from scratch. No real photographs are used, so nothing here belongs to anyone.

Usage: python3 Scripts/make_test_assets.py TestAssets   (needs numpy, Pillow, piexif and ffmpeg)
"""
import datetime, math, os, shutil, subprocess, sys
import numpy as np, piexif
from PIL import Image, ImageDraw, ImageFilter, ImageFont

out = sys.argv[1]
shutil.rmtree(out, ignore_errors=True); os.makedirs(out)
W, H = 2400, 1800

def noise(rng, w, h, cells):
    g = rng.random((cells + 1, cells * 2 + 1)).astype(np.float32)
    return np.asarray(Image.fromarray(g).resize((w, h), Image.BICUBIC))

def ridge(rng, w, base, amp):
    x = np.linspace(0, 1, w); y = np.zeros(w)
    for o in range(1, 8): y += np.sin(x * math.tau * 2 ** o * 0.55 + rng.random() * 9) * amp / 1.75 ** o
    return base + y

PALETTES = {  # sky top, sky bottom, far, near, sun
    "dawn": ((58, 84, 132), (246, 190, 150), (128, 122, 150), (32, 44, 58), (255, 232, 190)),
    "noon": ((62, 132, 200), (196, 226, 238), (120, 156, 164), (44, 88, 60), (255, 252, 236)),
    "dusk": ((40, 34, 82), (236, 120, 92), (104, 62, 106), (22, 18, 40), (255, 204, 130)),
    "mist": ((150, 170, 176), (226, 232, 228), (166, 184, 182), (66, 92, 88), (250, 250, 244)),
    "gold": ((106, 152, 176), (250, 216, 142), (186, 148, 96), (84, 58, 36), (255, 240, 190)),
}

def landscape(seed, palette, shift=0, sea=False):
    rng = np.random.default_rng(seed)
    top, bottom, far, near, sun = [np.array(c, np.float32) for c in PALETTES[palette]]
    t = np.linspace(0, 1, H)[:, None, None] ** 1.3
    img = np.broadcast_to(top * (1 - t) + bottom * t, (H, W, 3)).copy()
    img += (noise(rng, W, H, 7)[..., None] - 0.5) * 46 * (1 - t)
    yy, xx = np.mgrid[0:H, 0:W]
    sx, sy = W * (0.2 + 0.6 * rng.random()) + shift, H * (0.22 + 0.2 * rng.random())
    d = np.hypot(xx - sx, yy - sy)
    img += (sun - img) * np.clip(1.25 - d / 95, 0, 1)[..., None]
    img += (sun - img) * (np.exp(-d / 420) * 0.55)[..., None]
    grain = rng.random((H, W)).astype(np.float32) - 0.5
    for layer in range(4):
        k = layer / 3
        line = ridge(rng, W + 400, H * (0.52 + 0.13 * layer), H * (0.10 - 0.015 * layer))
        line = line[200 + int(shift * (0.4 + k)):][:W]
        colour = far * (1 - k) + near * k
        mask = yy > line[None, :]
        depth = np.clip((yy - line[None, :]) / 500, 0, 1)
        tex = noise(rng, W, H, 60) - 0.5
        body = colour[None, None] * (1.12 - 0.4 * depth[..., None]) + (tex * 44 * (0.4 + k) + grain * 34 * k)[..., None]
        img = np.where(mask[..., None], body, img)
    if sea:
        level = int(H * 0.74)
        ref = img[level - (H - level):level][::-1] * 0.72 + bottom * 0.12
        ripple = np.sin(yy[level:] * 0.24 + noise(rng, W, H - level, 24) * 26) * 15
        img[level:] = ref + ripple[..., None]
    img += grain[..., None] * 9
    im = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8))
    if palette in ("noon", "mist", "gold"):
        dr = ImageDraw.Draw(im); r2 = np.random.default_rng(seed + 99)
        for _ in range(16):  # trees
            x, s = int(r2.random() * W - shift * 1.4), 120 + int(r2.random() * 220); y = H - int(r2.random() * 120)
            c = tuple(int(v * (0.5 + 0.35 * r2.random())) for v in near)
            for j in range(6): dr.polygon([(x, y - s * (1.15 - j * 0.16)), (x - s * (0.08 + j * 0.05), y - s * (0.85 - j * 0.15)), (x + s * (0.08 + j * 0.05), y - s * (0.85 - j * 0.15))], fill=c)
    return im

def city(seed):
    rng = np.random.default_rng(seed)
    t = np.linspace(0, 1, H)[:, None, None]
    im = Image.fromarray(np.broadcast_to(np.array((16, 22, 48)) * (1 - t) + np.array((120, 70, 96)) * t, (H, W, 3)).astype(np.uint8).copy())
    d = ImageDraw.Draw(im)
    for layer in range(3):
        x = -20
        while x < W:
            w, h = int(110 + rng.random() * 180), int(H * (0.3 + rng.random() * 0.45) * (1 - layer * 0.22))
            c = tuple(int(v) for v in np.array((46, 44, 72)) * (1 - layer * 0.3)); d.rectangle((x, H - h, x + w, H), fill=c)
            for wy in range(H - h + 24, H - 20, 42):
                for wx in range(x + 16, x + w - 24, 34):
                    if rng.random() < 0.42: d.rectangle((wx, wy, wx + 14, wy + 22), fill=(255, int(190 + rng.random() * 50), int(110 + rng.random() * 60)))
            x += w + int(rng.random() * 26)
    return im

def font(size, bold=False):
    return ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans%s.ttf" % ("-Bold" if bold else ""), size)

def screenshot(i):
    im = Image.new("RGB", (1179, 2556), (244, 246, 248)); d = ImageDraw.Draw(im); rng = np.random.default_rng(i)
    d.rectangle((0, 0, 1179, 300), fill=[(28, 92, 160), (150, 60, 90), (40, 120, 90)][i % 3]); d.text((60, 190), ["Bus times", "Recipe notes", "Order summary"][i % 3], font=font(68, True), fill="white")
    for r in range(12):
        y = 380 + r * 170; d.rounded_rectangle((50, y, 1129, y + 140), 24, fill="white")
        d.text((90, y + 24), "Line %d" % rng.integers(10, 400), font=font(40, True), fill=(30, 40, 50)); d.text((90, y + 80), "Example text %d" % rng.integers(1000, 9999), font=font(32), fill=(110, 120, 130))
    return im

def receipt():
    im = Image.new("RGB", (1500, 2000), (120, 96, 74)); d = ImageDraw.Draw(im); d.rectangle((280, 120, 1220, 1880), fill=(250, 249, 244))
    rows = ["EXAMPLE MARKET", "Receipt 0042", "", "Rice 5kg   1250.00", "Tea         340.50", "Milk        480.00", "Eggs        560.00", "", "SUBTOTAL   2630.50", "TAX           0.00", "TOTAL      2630.50", "CASH       3000.00", "CHANGE      369.50"]
    for i, r in enumerate(rows): d.text((350, 210 + i * 118), r, font=font(62, i in (0, 10)), fill=(24, 24, 26))
    return im

def save(im, name, when, quality=90, screenshot=False):
    path = f"{out}/{name}"; s = when.strftime("%Y:%m:%d %H:%M:%S")
    if screenshot:
        ex = piexif.dump({"Exif": {piexif.ExifIFD.UserComment: b"ASCII\0\0\0Screenshot", piexif.ExifIFD.DateTimeOriginal: s}}); im.save(path, exif=ex); return
    ex = piexif.dump({"0th": {piexif.ImageIFD.DateTime: s, piexif.ImageIFD.Make: "Synthetic"}, "Exif": {piexif.ExifIFD.DateTimeOriginal: s, piexif.ExifIFD.DateTimeDigitized: s}})
    im.save(path, quality=quality, exif=ex)

day = lambda y, m, d, h=10, mi=0, s=0: datetime.datetime(y, m, d, h, mi, s)
n = 100
def nxt():
    global n; n += 1; return n

unique = [("dawn", 1, 2019), ("noon", 2, 2020), ("dusk", 3, 2020), ("mist", 4, 2021), ("gold", 5, 2022), ("noon", 6, 2022), ("dusk", 7, 2023), ("gold", 8, 2023), ("dawn", 9, 2024), ("mist", 10, 2024)]
for p, s, y in unique: save(landscape(s, p, sea=s % 2 == 0), f"IMG_0{nxt()}.JPG", day(y, s, 3 + s), 86)
for i in range(3): save(city(40 + i), f"IMG_0{nxt()}.JPG", day(2023 + i % 2, 10, 5 + i, 21), 86)

# Exact copies: the very same file under a second name
for s, p, y in ((21, "gold", 2021), (22, "noon", 2023), (23, "dusk", 2024)):
    a = f"IMG_0{nxt()}.JPG"; save(landscape(s, p, sea=s == 23), a, day(y, 6, 11), 88); shutil.copy(f"{out}/{a}", f"{out}/IMG_0{nxt()}.JPG")

# Re-saved smaller copies, as chat apps make them
for s, p in ((31, "noon"), (32, "mist")):
    im = landscape(s, p); save(im, f"IMG_0{nxt()}.JPG", day(2022, 3, s - 20), 92); save(im.resize((1280, 960), Image.LANCZOS), f"IMG-2022031{s-30}-WA000{s-30}.JPG", day(2022, 4, s - 20), 72)

# Several takes of one scene, half a minute apart; the middle one is sharpest
for k, blur in enumerate((5, 0, 3, 6)):
    im = landscape(51, "dawn", shift=k * 45, sea=True)
    save(im.filter(ImageFilter.GaussianBlur(blur)) if blur else im, f"IMG_0{nxt()}.JPG", day(2023, 8, 19, 18, 5, 0) + datetime.timedelta(seconds=30 * k), 88)

# Rapid-fire shots, one second apart
for k in range(4): save(landscape(61, "gold", shift=k * 12), f"IMG_0{nxt()}.JPG", day(2024, 5, 2, 9, 0, k), 86)

# Blurry throughout
for s, p in ((71, "noon"), (72, "gold")): save(landscape(s, p).filter(ImageFilter.GaussianBlur(26)), f"IMG_0{nxt()}.JPG", day(2023, 2, s - 60), 86)

for i in range(3): save(screenshot(i), f"IMG_0{nxt()}.PNG", day(2024, 9, 1 + i), screenshot=True)
save(receipt(), f"IMG_0{nxt()}.JPG", day(2024, 9, 12), 90)

def video(im, name, seconds, when, size, rate):
    im.save("/tmp/pw_frame.png")
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-loop", "1", "-i", "/tmp/pw_frame.png", "-t", str(seconds), "-r", "30", "-vf", f"zoompan=z='1+0.0012*on':d=1:s={size}:fps=30,noise=alls=12:allf=t", "-c:v", "libx264", "-preset", "fast", "-b:v", rate, "-pix_fmt", "yuv420p", "-metadata", "creation_time=" + when.strftime("%Y-%m-%dT%H:%M:%SZ"), f"{out}/{name}"], check=True)
video(landscape(81, "dusk", sea=True), "IMG_0301.MP4", 8, day(2023, 7, 1), "1920x1080", "4M")
video(landscape(82, "noon"), "IMG_0302.MP4", 5, day(2024, 1, 9), "1280x720", "1500k")
video(screenshot(1).crop((0, 0, 1178, 2096)), "RPReplay_Final1712000000.MP4", 4, day(2024, 4, 1), "720x1280", "900k")

# A portrait stored sideways with an EXIF rotation, the way phones save them. The sun must end up at the top.
im = landscape(91, "gold").resize((4032, 3024), Image.LANCZOS).crop((880, 0, 3148, 3024))
s = day(2022, 9, 9).strftime("%Y:%m:%d %H:%M:%S")
im.transpose(Image.ROTATE_90).save(f"{out}/IMG_0401.JPG", quality=85, exif=piexif.dump({"0th": {piexif.ImageIFD.Orientation: 6}, "Exif": {piexif.ExifIFD.DateTimeOriginal: s}}))

def clip(scenes, name, when, size, rate):
    """Two seconds of each scene, so a video has several different moments."""
    parts = []
    for k, im in enumerate(scenes): im.save(f"/tmp/pw_{k}.png"); parts += ["-loop", "1", "-t", "2", "-i", f"/tmp/pw_{k}.png"]
    chain = "".join(f"[{k}:v]scale={size},setsar=1[v{k}];" for k in range(len(scenes))) + "".join(f"[v{k}]" for k in range(len(scenes))) + f"concat=n={len(scenes)}:v=1,fps=30[o]"
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", *parts, "-filter_complex", chain, "-map", "[o]", "-c:v", "libx264", "-b:v", rate, "-pix_fmt", "yuv420p", "-metadata", "creation_time=" + when.strftime("%Y-%m-%dT%H:%M:%SZ"), f"{out}/{name}"], check=True)
a, b, c, d, e = landscape(101, "dawn"), city(102), landscape(103, "noon", sea=True), landscape(104, "dusk"), landscape(105, "mist")
clip([a, b, c, d, e], "IMG_0311.MP4", day(2023, 11, 5), "1440:1080", "3M")
clip([a, b, c, d, e], "VID-20231106-WA0001.MP4", day(2023, 11, 6), "640:480", "500k")  # the same video, as a chat app saves it
clip([a, c, e, b, city(106)], "VID-20231107-WA0002.MP4", day(2023, 11, 7), "1440:1080", "3M")  # same opening and length, different video
