# Performance

Also covers `PERFORMANCE_BENCHMARKS.md` and `PERFORMANCE_REPORT.md` from the earlier briefs.

**No iPhone figures exist yet.** 1,000, 10,000 and 30,000 items on a phone are pending. *Settings → Device check* measures them.

## Engine on a Mac

GitHub-hosted Mac (Apple M1, virtual), release build, generated pictures. Loading previews and running Vision are left
out, and on a phone those take most of the time.

@@BENCH@@

## Whole app on a simulator

449 drawn items, debug build, no Neural Engine, 3 virtual cores.

| | |
|---|---|
| Full scan | 327 s, 728 ms per item |
| Loading one preview / analysing it | 12 ms / 1,362 ms |
| Second scan, nothing changed | 0.04 s |
| Memory, start / peak | 116 MB / 168 MB |
| Index | 2.1 MB |
| Grid picture until sharp, median / 95th percentile | 10 ms / 21 ms |
| Review picture until sharp, median / 95th percentile | 10 ms / 27 ms |

Vision runs without its accelerator here, so the scan time says nothing about an iPhone. The pictures were local, so
iCloud loading time is not included either.

## What keeps it bounded

| Resource | Limit |
|---|---|
| Items analysed at once | 4, then 2 in Low Power Mode or when warm, 1 when very hot |
| Items per database transaction | 64 |
| Picture cache | 160 MB. The oldest pictures go first, and it empties on a memory warning |
| Off-screen pictures | The request is cancelled once no view needs it |
| Same picture asked for twice | One request |
| Previews from iCloud during a scan | Wi-Fi only, never in Low Data Mode |

## Not measured

Dropped frames while scrolling, battery use, heat over a long scan, and iCloud loading time. All need a phone.
