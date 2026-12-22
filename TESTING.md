# Testing

| Suite | Where | What |
|---|---|---|
| `PhotoWiseCoreTests` | macOS and Linux | 91 tests: hashing, grouping, pictures, consistency, scan, index, upgrade, deletion |
| `PhotoWiseMediaTests` | macOS | 11 tests on Apple's real Vision models |
| `PhotoKitIntegrationTests` | iOS simulator | The PhotoKit services against a real photo library |
| `JourneyTests` | iOS simulator | Permission, scan, review, refusing and confirming a real deletion, relaunch; dark mode with large text |
| `ResilienceTests` | iOS simulator | Killed scan, device check, refused and limited access |

Results are in [V2_TEST_RESULTS](Reports/V2_TEST_RESULTS.md), and accuracy in [its own report](Reports/DUPLICATE_DETECTION_ACCURACY_REPORT.md).

```sh
cd Packages/PhotoWiseKit && swift test
PHOTOWISE_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter ScaleTests
```

The simulator's library is filled from `TestAssets`, drawn by `Scripts/make_test_assets.py`. No real photos are used as
fixtures. One Vision test reads the wallpapers that ship with macOS.

## Not covered

A physical iPhone, a real iCloud library, background scans, real Live Photos, RAW files and camera bursts, and VoiceOver
by ear. [REAL_DEVICE_TEST_PLAN](Reports/REAL_DEVICE_TEST_PLAN.md) lists the steps.
