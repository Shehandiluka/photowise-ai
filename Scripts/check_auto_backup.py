"""Makes large test videos, and compares what PhotoWise Backup saved with them.

make FOLDER N   writes N playable videos of 110 MB and up
check FOLDER SAVED [N]   every video in FOLDER (or N of them) must be in SAVED, byte for byte
"""
import glob, hashlib, os, struct, sys
folder = sys.argv[2]
def digest(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        while b := f.read(1 << 20): h.update(b)
    return h.hexdigest()
if sys.argv[1] == "make":
    os.makedirs(folder, exist_ok=True)
    clip = open(os.path.join(os.path.dirname(__file__), "../TestAssets/IMG_0301.MP4"), "rb").read()
    start = len(os.listdir(folder))
    for i in range(start, start + int(sys.argv[3])):
        # A "free" box at the end: players skip it, and random bytes make each file different.
        n = 106_000_000 + i * 17_000_003
        with open(f"{folder}/IMG_90{i:02}.MP4", "wb") as f: f.write(clip + struct.pack(">I", n + 8) + b"free" + os.urandom(n))
else:
    want = {digest(p): os.path.basename(p) for p in glob.glob(folder + "/*")}
    have = {digest(p): p for p in glob.glob(sys.argv[3] + "/*/*")}
    print("AUTO saved:", sorted(have.values()))
    lost = [n for h, n in want.items() if h not in have]
    print("AUTO missing or changed:", lost, "left over:", os.listdir(sys.argv[3] + "/.incoming"))
    sys.exit(1 if lost or len(have) != len(want) else 0)
