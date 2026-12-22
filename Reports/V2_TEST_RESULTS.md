# V2 test results

Also covers `TEST_RESULTS.md`. Version 2.0.0, 22 December 2026. Xcode 26.3, iOS 26.2 simulator, on GitHub's Macs.

| Run | Result |
|---|---|
| Core and Vision on macOS | 102 tests: 96 passed, 0 failed, 6 skipped (2 benchmarks, 3 accuracy tests, 1 data export). The skipped ones were run separately |
| Core on Linux | 91 tests: 86 passed, 0 failed, 5 skipped |
| Simulator | 7 tests, all passed: full journey, integration, dark mode with large text, killed scan, device check, refused access, limited access |
| Release build and IPA | Built. Published only when every simulator test passes |

## What has been shown where

| Feature | Implemented | Simulator or Mac | Physical iPhone |
|---|---|---|---|
| Sharp pictures at three sizes | Yes | Tested, local photos | Not yet verified |
| Pictures fetched from iCloud | Yes | Stand-ins only | Not yet verified |
| Video frames and playback | Yes | Tested | Not yet verified |
| Exact, near and burst groups | Yes | Tested | v1.0.0 only |
| Similar photos | Yes | On a Mac. Not on the simulator | v1.0.0 only, results not checked |
| Duplicate videos by frames | Yes | Tested, 4 made-up videos | Not yet verified |
| Confidence labels, one-tap marking only when sure | Yes | Tested | Not yet verified |
| Categories | Yes | Measured on a Mac | Not yet verified |
| Safe deletion | Yes | Tested, both answers | Not yet verified |
| Full, limited and refused access | Yes | Tested | Full access, v1.0.0 only |
| Scan continues after being killed | Yes | Tested | Not yet verified |
| Update from version 1 keeps decisions | Yes | Unit test with a version 1 database | Not yet verified |
| Low Data Mode, mobile data rules | Yes | Not tested | Not yet verified |
| Background scan | Yes | Not tested | Not yet verified |
| 30,000 items | Yes | Engine only, on a Mac | Not yet verified |
| VoiceOver | Labels | Not tested | Not yet verified |

## Bugs the tests caught on the way

- Unrelated photos matched when the Vision model is broken, as on the simulator. The model is now checked first.
- The app stalled when Vision ran on Swift's shared threads.
- The five deletion and index bugs in the [audit](V1.1_PRODUCTION_AUDIT.md).
