"""Collects public, openly licensed pictures for the accuracy evaluation. Runs on a CI machine; nothing is redistributed.

  Open Images V7, validation set  pictures CC BY 2.0, labels CC BY 4.0, labels checked by people
  TUM RGB-D benchmark             CC BY 4.0, handheld video of rooms and people, used for "same scene, another moment"
  Drawn here                      chat screenshots that differ only in text, receipts and documents

Usage: fetch_eval_data.py OUT
"""
import collections, concurrent.futures as cf, csv, io, json, os, random, sys, tarfile, urllib.request
from PIL import Image, ImageDraw, ImageFont
out = sys.argv[1]; random.seed(7)
for d in ("unrelated", "category", "sequence", "screens"): os.makedirs(f"{out}/{d}", exist_ok=True)

def get(url, tries=3):
    for k in range(tries):
        try: return urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "photowise-eval"}), timeout=60).read()
        except Exception as e: err = e
    raise err

def first(*urls):
    for u in urls:
        try: d = get(u); print("ok", u, len(d)); return d.decode()
        except Exception as e: print("failed", u, e)
    sys.exit("no source worked")

base = "https://storage.googleapis.com/openimages"
names = {r[0]: r[1] for r in csv.reader(io.StringIO(first(f"{base}/v7/oidv7-class-descriptions.csv", f"{base}/v6/oidv6-class-descriptions.csv", f"{base}/v5/class-descriptions.csv"))) if len(r) > 1}
rows = csv.DictReader(io.StringIO(first(f"{base}/v7/oidv7-val-annotations-human-imagelabels.csv", f"{base}/v5/validation-annotations-human-imagelabels.csv")))
want = {
    "document": ["Document", "Newspaper", "Handwriting", "Letter", "Book"], "receipt": ["Receipt"],
    "food": ["Food", "Dish", "Dessert", "Fruit", "Baked goods", "Fast food"], "pets": ["Cat", "Dog", "Rabbit", "Hamster", "Parrot"],
    "people": ["Person", "Human face", "Woman", "Man", "Child", "Girl", "Boy", "Baby"],
    "nature": ["Mountain", "Forest", "Flower", "Beach", "Waterfall", "Lake", "Desert", "Sunset", "Jungle"],
    "travel": ["Castle", "Monument", "Tower", "Bridge", "Skyscraper", "Airplane", "Lighthouse", "Ruins", "Statue", "Cityscape"],
}
bucket = {n: c for c, l in want.items() for n in l}
positive = collections.defaultdict(set)
for r in rows:
    if float(r["Confidence"]) == 1: positive[r["ImageID"]].add(names.get(r["LabelName"], ""))
print("labelled images", len(positive))
pick = collections.defaultdict(list)
ids = sorted(positive); random.shuffle(ids)
for i in ids:
    b = {bucket[n] for n in positive[i] if n in bucket}
    # Only pictures that people placed in exactly one of our categories have a clear right answer.
    pick[next(iter(b)) if len(b) == 1 else "other" if not b and len(positive[i]) >= 2 else "mixed"].append(i)
print({k: len(v) for k, v in pick.items()})
jobs = [("category", i, c) for c in list(want) + ["other"] for i in pick[c][:130]]
used = {i for _, i, _ in jobs}
jobs += [("unrelated", i, "") for i in ids if i not in used][:1300]

def fetch(j):
    folder, i, c = j
    try:
        d = get(f"https://open-images-dataset.s3.amazonaws.com/validation/{i}.jpg"); im = Image.open(io.BytesIO(d)); im.load()
        open(f"{out}/{folder}/{(c + '_') if c else ''}{i}.jpg", "wb").write(d); return True
    except Exception: return False
with cf.ThreadPoolExecutor(24) as ex: ok = list(ex.map(fetch, jobs))
print("downloaded", sum(ok), "of", len(jobs))

# The validation set has very few receipts, so take those of the test set as well.
try:
    have = 0
    for r in csv.DictReader(io.StringIO(first(f"{base}/v7/oidv7-test-annotations-human-imagelabels.csv", f"{base}/v5/test-annotations-human-imagelabels.csv"))):
        if names.get(r["LabelName"]) == "Receipt" and float(r["Confidence"]) == 1 and have < 80:
            try: open(f"{out}/category/receipt_{r['ImageID']}.jpg", "wb").write(get(f"https://open-images-dataset.s3.amazonaws.com/test/{r['ImageID']}.jpg")); have += 1
            except Exception: pass
    print("extra receipts", have)
except BaseException as e: print("extra receipts failed", e)

# One frame a second from handheld video. The camera and people keep moving, as between two shots of one moment.
for name, room in (("freiburg3_sitting_xyz", 3), ("freiburg3_walking_static", 3), ("freiburg1_room", 1), ("freiburg2_desk_with_person", 2)):
    url = f"https://cvg.cit.tum.de/rgbd/dataset/freiburg{room}/rgbd_dataset_{name}.tgz"
    try:
        with urllib.request.urlopen(url, timeout=60) as r, tarfile.open(fileobj=r, mode="r|gz") as t:
            seen, kept = set(), 0
            for m in t:
                if "/rgb/" in m.name and m.name.endswith(".png"):
                    stamp = float(os.path.basename(m.name)[:-4])
                    # The archive is not in order of time, so take one frame from each second.
                    if int(stamp * 2) not in seen:
                        Image.open(io.BytesIO(t.extractfile(m).read())).convert("RGB").save(f"{out}/sequence/{name}_{kept:03d}.png"); seen.add(int(stamp * 2)); kept += 1
                if kept >= 70: break
        print("sequence", name, kept)
    except Exception as e: print("sequence failed", name, e)

def font(s):
    for p in ("/System/Library/Fonts/Helvetica.ttc", "/System/Library/Fonts/Supplemental/Arial.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"):
        if os.path.exists(p): return ImageFont.truetype(p, s)
W = "ok sure see you at the bus stop tomorrow morning can bring rice milk eggs please call when home thanks photo is ready price was high today send address again meeting moved friday".split()
def chat(seed, lines):
    im = Image.new("RGB", (1179, 2556), (236, 229, 221)); d = ImageDraw.Draw(im); r = random.Random(seed)
    d.rectangle((0, 0, 1179, 220), fill=(18, 94, 84)); d.text((180, 120), "Example chat", font=font(56), fill="white")
    y = 270
    for k in range(lines):
        me = k % 2; w = 760; x = 370 if me else 40
        d.rounded_rectangle((x, y, x + w, y + 150), 28, fill=(220, 248, 198) if me else "white"); d.text((x + 30, y + 45), " ".join(r.choice(W) for _ in range(5)), font=font(42), fill=(20, 20, 20)); y += 175
    return im
for s in range(40): chat(s, 12).save(f"{out}/screens/chat_{s:02d}.png")
for s in range(20):  # one conversation, one message apart: the hardest case
    a = chat(500 + s, 12); d = ImageDraw.Draw(a); a.save(f"{out}/screens/edit_{s:02d}_a.png")
    d.rectangle((60, 1200, 780, 1300), fill="white"); d.text((70, 1215), "changed %d" % s, font=font(42), fill=(20, 20, 20)); a.save(f"{out}/screens/edit_{s:02d}_b.png")
for s in range(40):
    r = random.Random(900 + s); im = Image.new("RGB", (1500, 2000), tuple(r.randint(60, 170) for _ in range(3))); d = ImageDraw.Draw(im); d.rectangle((300, 120, 1200, 1880), fill=(250, 249, 244))
    items = [f"{r.choice(['Rice', 'Tea', 'Milk', 'Bread', 'Soap'])}   {r.randint(1, 900)}.{r.randint(10, 99)}" for _ in range(7)]
    for k, t in enumerate(["SHOP %d" % s, "Receipt %04d" % r.randint(1, 9999), *items, "SUBTOTAL  910.50", "TAX  12.00", "TOTAL  922.50", "CASH  1000.00"]): d.text((360, 190 + k * 122), t, font=font(58), fill=(25, 25, 25))
    im.rotate(r.uniform(-4, 4), fillcolor=im.getpixel((5, 5))).save(f"{out}/category/drawnreceipt_{s:02d}.jpg", quality=85)
json.dump({k: len(os.listdir(f"{out}/{k}")) for k in ("unrelated", "category", "sequence", "screens")}, open(f"{out}/counts.json", "w")); print(open(f"{out}/counts.json").read())
