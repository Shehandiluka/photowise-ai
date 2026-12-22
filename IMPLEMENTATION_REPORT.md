# Implementation report

This describes version 1.0.0. Version 2 is covered by the reports listed in [README.md](README.md).

## Completed and tested on a simulator or Mac

- Onboarding, permission flow, five tabs, light and dark mode
- PhotoKit indexing, previews of 512 px at most, incremental scans
- Pause, resume, cancel, and continuing after the app is closed
- Exact duplicates (SHA-256), near duplicates (pHash and dHash), bursts
- Quality scores with explanations, blurry photos
- Screenshots, screen recordings, videos by size
- Smart Review, side-by-side comparison with shared zoom
- Safe deletion, including refusal and verification
- Storage charts, deletion history, Google Photos Assistant, settings, privacy screen

## Built, only partly tested

| Feature | Tested | Still open |
|---|---|---|
| Similar photos | On macOS with real Vision models | On an iPhone |
| Categories | Label names, rules and receipt reading on macOS | Accuracy on real photos. Nothing has been measured |
| Limited access, iCloud-only items | With stand-ins | With a real iCloud library |
| Similar videos | Rules, using one still per video and the length | Real pairs of videos |
| Video player and frame strip | Compiles | Not opened by a test |
| Background scan | Compiles, scheduled | iOS has to run it on a phone |
| Accessibility | Labels, large text screenshots | VoiceOver by ear |

## Not implemented

- **Scanning or cleaning Google Photos.** Google's API has not allowed it since 31 March 2025. The assistant guides the user instead.
- **Google sign-in and the Picker API.** They would add credentials without helping any cleaning feature.
- **Signed TestFlight or App Store upload.** Needs the Apple Developer account.
- **Launch screen artwork.** A plain background colour is used, as Apple recommends.
- **Languages other than English.**

## Differences from the brief

- Logic is in a Swift package, not in the app's service folders.
- SQLite, not SwiftData.
- Similar photos are searched within one hour of each other, not across the whole library.

## Bugs the tests found, now fixed

1. Opening the delete sheet crashed the app.
2. A scan started at launch could stall for good.
3. Where the Vision model is broken, unrelated photos showed as a 100% match.
4. Fast shots in a burst were counted as duplicates.
5. The selection bar covered the review buttons.
6. The home screen briefly said "not scanned yet" at launch.

## Results

- Build: succeeded, Xcode 26.3, iOS 26.2 SDK, deployment target iOS 17
- Core and Vision: 69 tests, 67 passed, 0 failed, 2 skipped. The two skipped benchmarks were run separately and passed
- Simulator: 3 tests, 3 passed

Details and benchmarks are in [TESTING.md](TESTING.md).

## Known limits

- File sizes come from an undocumented PhotoKit key. If Apple removes it, the app shows estimates.
- Screenshots that differ only in small text may be grouped. The app warns about this.
- Space is freed only once Recently Deleted is emptied.

## Next

1. Try it on an iPhone, first on a few photos you can afford to lose.
2. Measure a full scan of the 30,000-item library: time, heat and memory.
3. Check similar photos and categories against real pictures, and adjust.
4. Set up signing and TestFlight.
