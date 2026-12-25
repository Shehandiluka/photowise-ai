# Architecture

```
PhotoWiseAI (SwiftUI app)            PhotoKit, UI, background scan
 ├─ App            state, navigation, dependency setup
 ├─ Features       one folder per screen area
 ├─ Services       PhotoKit library, analyzer, thumbnails, links to Google Photos
 └─ DesignSystem   colours, type, contact-sheet frame and pencil marks
Packages/PhotoWiseKit
 ├─ PhotoWiseMedia Vision requests (iOS and macOS)
 └─ PhotoWiseCore  pure Swift: hashing, quality, grouping, SQLite index, scan engine, deletion
```

The brief suggested one app target with service folders. The logic lives in a Swift package instead, so the compiler
stops it from depending on UI or PhotoKit, and its tests run in seconds without a simulator.

`AssetLibrary` and `AssetAnalyzer` are the two protocols between the core and the outside world. `AppEnvironment`
builds the real ones; tests pass fakes.

## Scan

1. **Index.** Reads metadata in batches of 500. File sizes are read only for new or changed items. Items the library no
   longer shows are removed, but only after a full, successful pass.
2. **Analyze.** Takes pending items 64 at a time, up to 4 at once (2 in Low Power Mode or when hot, 1 when critical).
   Each needs a preview of at most 512 px. If the phone has only a tiny copy, Photos may fetch a preview, on Wi-Fi only. Each batch is one database transaction.
3. **Compare.** SHA-256 over the original bytes, only for items that share type, dimensions and size with another.
4. **Group.** Rebuilds all groups from saved results.

The database is the checkpoint. An item stays pending until its result is saved, so a killed app loses one batch at most.

## Matching

| Group | Rule |
|---|---|
| Exact | Same SHA-256 over every original resource, including a Live Photo's video |
| Near | pHash ≤ 6 bits and dHash ≤ 10 bits apart, same shape, and not two separate camera shots. Screenshots: ≤ 1 bit |
| Video | Same length and matching frames at 10, 30, 50, 70 and 90% |
| Burst | Same burst identifier, or 3+ alike shots with gaps of 2 s or less |
| Similar | Vision feature-print distance ≤ 0.5 to the group's anchor, taken within an hour |

- Members are compared with the group's anchor, never chained.
- The pHash index splits each hash into 8 bytes. Hashes 7 or fewer bits apart must share one byte, so no match is missed.
- Two camera shots with different capture times are never called duplicates, however alike they look.
- Only the recommended photo of a group moves on to the next, looser stage.

Every group has a confidence: identical, very high, high or possible. Only high and above count towards the space that could
be freed. A pair seen only as tiny copies is never more than possible.

A near pair is found by hash or by Vision, then checked by laying two 48-pixel copies over each other (`Thumbprint`). The search
over all pairs runs in blocks through Accelerate (`SimilaritySearch`).

## Copy to a computer

`BackupServer` in the core speaks HTTP, checks the code and writes ZIP as a stream. `BackupService` in the app gives it a
`NWListener`, and `PhotoKitBackupSource` the files. Reading waits for the network, so a large video never fills the memory.

## Automatic backup

A small Go program in `Desktop/` runs on the user's Windows computer. The phone finds it, asks what is missing and sends that.

- **Pairing.** The computer's QR code carries a random 256-bit key, so the key never crosses the network. The link opens PhotoWise, which asks first.
- **Sealing.** Each message is AES-256-GCM under that key, bound to its purpose. An answer is bound to its question, so an old "saved" can't be replayed. Plain HTTP below it, since nobody could check a certificate for a home computer.
- **Pieces.** Videos go in 8 MB pieces, straight from Photos and without a copy on the phone. What arrived stays, so any later run goes on from there.
- **Verified.** The computer reads the finished file back from its disk and compares SHA-256 with the phone's. Only then is it named, dated and called saved. It never writes over a file.
- **The computer is asked each time.** "On your computer" always means the file is there now, not that it once was.
- **Starting.** iOS starts no app when a Wi-Fi is joined, so a Shortcuts automation runs `BackUpVideosIntent`. From iOS 27 `LongRunningIntent` gives it the time it needs; before that it has 30 seconds per start. Opening the app and charging are further chances.

`AutoBackup` in the core holds the rules and knows neither network nor cryptography. `SealedLink` adds both.

## Pictures

`ImagePipeline` in the core decides what to ask for and when a picture is good enough. `PhotoKitImageFetcher` only passes
requests to PhotoKit. There are three levels: grid, review and full screen. Views never talk to PhotoKit.

## Decisions

- **SQLite, not SwiftData.** Batched writes, partial indexes and plain SQL totals over 30,000+ rows, and it runs in tests on any platform.
- **iOS 17 minimum.** Needed for Observation and the second revision of Vision's feature print.
- **Feature prints as 8-bit integers.** 772 bytes per item instead of 3 KB. A test checks the error against full precision.
- **Vision runs on its own queue.** Its `perform` call blocks. On Swift's shared threads that stalled a scan started at launch, which a test caught.
- **The feature-print model is checked before it is trusted.** The iOS simulator returns the same vector for every image. The app compares two very different pictures once per launch and turns similar photos off if they come out alike.
- **File size.** PhotoKit has no documented size property. The app probes the `fileSize` key on `PHAssetResource` and shows an estimate, labelled as one, if it is missing. **This is the one undocumented detail in the app.**
- **Screen recordings** are recognised by ReplayKit's file name, since iOS 17 has no public flag for them.
- **No third-party dependencies in the app.** The Windows program uses one, for drawing the QR code (MIT, in `Desktop/vendor`).
