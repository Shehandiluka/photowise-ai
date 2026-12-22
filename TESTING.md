# Testing

| Suite | Where | What |
|---|---|---|
| `PhotoWiseCoreTests` | macOS and Linux | 59 tests: hashing, grouping, quality, scan, index, deletion |
| `PhotoWiseMediaTests` | macOS | 10 tests on Apple's real Vision models |
| `PhotoKitIntegrationTests` | iOS simulator | The PhotoKit services against a real photo library |
| `JourneyTests` | iOS simulator | Permission, scan, review, refusing and confirming a real deletion, relaunch; dark mode with large text |

```sh
cd Packages/PhotoWiseKit && swift test
PHOTOWISE_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter ScaleTests
```

The simulator's library is filled from `TestAssets`, drawn by `Scripts/make_test_assets.py`. No real photos are used as
fixtures. One Vision test reads the wallpapers that ship with macOS.

## Benchmarks

GitHub-hosted Mac (Apple M1, virtual), release build, 22 December 2026.

| Items | Scan | Regroup | Rescan, no changes | Memory after | Index size | Planted near copies found |
|---|---|---|---|---|---|---|
| 1,000 | 0.6 s | 0.02 s | 0.03 s | 9 MB | 1.7 MB | 20 of 20 |
| 10,000 | 5.5 s | 0.19 s | 0.31 s | 12 MB | 17 MB | 200 of 200 |
| 30,000 | 11.0 s | 0.56 s | 0.84 s | 22 MB | 50 MB | 600 of 600 |

No unrelated items were matched. **These are not iPhone scan times.** Pictures are generated, so loading previews and
running Vision are left out, and on a phone those two take most of the time. Memory is measured before and after, not at its peak.

## Vision calibration

On 12 macOS wallpapers, cropped copies measured 0.15 to 0.51 from their originals (median 0.27). Different wallpapers had a
median of 1.09. The default threshold for similar photos is 0.5.

## Not covered

- **A physical iPhone.** Speed, heat, battery and peak memory with a real library are unknown.
- **Similar photos and categories on iOS.** The simulator's Vision models don't give usable results. Both are tested on macOS only.
- **iCloud-only items and limited access** are tested with stand-ins, not with a real iCloud library.
- **Background scans.** iOS decides when they run, so they need a real phone.
- **Real Live Photos, RAW files and camera bursts.** The planted burst is recognised by timing.
- **VoiceOver.** Labels are written, but nobody has listened to them.
