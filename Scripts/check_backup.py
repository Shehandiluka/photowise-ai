"""Plays the part of the computer: logs in to PhotoWise's backup page, copies everything, and compares every byte.

Usage: check_backup.py FOLDER_WITH_ORIGINALS   (the app must show its backup screen, started with -backupCodeForTesting)
"""
import hashlib, http.cookiejar, io, json, os, sys, time, urllib.error, urllib.request, zipfile
base = "http://127.0.0.1:8080"
web = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
def get(p, body=None, kind="application/json"):
    return web.open(urllib.request.Request(base + p, data=body, headers={"Content-Type": kind} if body else {}), timeout=120)
for _ in range(120):
    try: page = get("/").read(); break
    except Exception: time.sleep(2)
else: sys.exit("BACKUP the page never came up")
print("BACKUP page", len(page)); time.sleep(15)  # leaves the test time to see the code
try: get("/api/shelves"); sys.exit("BACKUP served without a code!")
except urllib.error.HTTPError as e: print("BACKUP without code", e.code)
get("/api/login", b"123456", "text/plain")
shelves = {s["key"]: s for s in json.load(get("/api/shelves"))}
items = json.load(get("/api/items?shelf=all"))
print("BACKUP shelves", {k: v["count"] for k, v in shelves.items()}, "items", len(items))
import urllib.parse
thumb = get("/api/thumb?id=" + urllib.parse.quote(items[0]["id"])).read()
print("BACKUP thumb bytes", len(thumb), thumb[:2] == b"\xff\xd8")
job = json.load(get("/api/job", json.dumps({"ids": [i["id"] for i in items]}).encode()))
got, t0, total = {}, time.time(), 0
for n, part in enumerate(job["parts"]):
    data = get(f"/get/{job['job']}/{n}").read(); total += len(data)
    z = zipfile.ZipFile(io.BytesIO(data)); assert z.testzip() is None
    for name in z.namelist(): got[name] = hashlib.sha256(z.read(name)).hexdigest()
    open(f"/tmp/backup{n}.zip", "wb").write(data)
print("BACKUP files", len(got), "bytes", total, "seconds", round(time.time() - t0, 2)); print("BACKUP sample", sorted(got)[:6])
want = {hashlib.sha256(open(os.path.join(sys.argv[1], f), "rb").read()).hexdigest(): f for f in os.listdir(sys.argv[1])}
have = set(got.values()); lost = [f for h, f in want.items() if h not in have]
state = json.load(get("/api/job")); print("BACKUP state", state)
again = sum(i["sent"] for i in json.load(get("/api/items?shelf=all"))); print("BACKUP marked as sent", again, "of", len(items))
print("BACKUP originals missing or changed:", lost)
sys.exit(1 if lost or again != len(items) or not all(p["state"] == "done" and p["missing"] == 0 for p in state["parts"]) else 0)
