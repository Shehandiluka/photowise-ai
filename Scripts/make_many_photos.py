"""Draws many small, all-different pictures for the large-library test. Usage: make_many_photos.py OUT COUNT"""
import datetime, os, sys
import numpy as np, piexif
from PIL import Image, ImageDraw
out, n = sys.argv[1], int(sys.argv[2]); os.makedirs(out, exist_ok=True)
for i in range(n):
    r = np.random.default_rng(i + 5000)
    im = Image.fromarray((r.random((5, 7, 3)) * 255).astype(np.uint8)).resize((1600, 1200), Image.BICUBIC); d = ImageDraw.Draw(im)
    for _ in range(14):
        x, y, w, h = r.random(4) * (1500, 1100, 500, 400); c = tuple(int(v) for v in r.integers(0, 256, 3))
        (d.ellipse if r.random() > .5 else d.rectangle)((x, y, x + w + 20, y + h + 20), fill=c)
    t = (datetime.datetime(2015, 1, 1) + datetime.timedelta(hours=7 * i)).strftime("%Y:%m:%d %H:%M:%S")
    im.save(f"{out}/IMG_{2000 + i}.JPG", quality=85, exif=piexif.dump({"Exif": {piexif.ExifIFD.DateTimeOriginal: t}}))
