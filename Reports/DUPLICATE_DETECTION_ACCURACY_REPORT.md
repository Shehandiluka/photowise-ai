# Duplicate and category accuracy

Also covers `DUPLICATE_ACCURACY.md`. Figures are for version 2.1, with those of 2.0 beside them.

## How it was measured

- 1,300 pictures from Open Images V7 and generated screens: originals with 13 kinds of altered copies, plus unrelated pictures
- 261 frames from real scenes, two per second, to act as different shots of one moment
- Fingerprints made with Apple's Vision on a Mac, matched by the app's own code
- Limits were chosen on one half. **All duplicate figures below are from the other half**, with the default setting

These are public pictures, not your library. Exact duplicates use SHA-256 and need no estimate.

## Near duplicates: are copies found?

| Copy | 2.0 | 2.1 (of 105) |
|---|---|---|
| Resized to 50% or 25% | 100% | 100% |
| Compressed again, JPEG 50 or 20 | 99.0% | 100% |
| Sent through a chat | 99.0% | 100% |
| Brighter, or black and white | 99.0% | 100% |
| Warmer colours | 96.2% | 97.1% |
| Cropped by 5% | 75.2% | 96.2% |
| Cropped by 10% | 13.3% | 95.2% |
| Cropped by 25% | 0% | 87.6% |
| With a caption added | 38.1% | 82.9% |
| Mirrored | 0% | 1.9% |

Leaving out mirrored copies, recall is 96.6% (1,217 of 1,260, 95% interval 95.4 to 97.5).

## Near duplicates: are different pictures mixed up?

| Pair | 2.0 | 2.1 |
|---|---|---|
| Unrelated pictures | 0 of 194,376 | 0 of 194,376 |
| Different screenshots | 0 of 780 | 0 of 780 |
| Different shots of one scene | 8 of 771 (1.0%), all *High confidence* | 6 of 2,085 (0.3%), all *Possible match* |

The scene test hides capture times, as chats do. The two versions were measured on different samples of the same scenes.
**None of the wrong pairs can be marked with one tap any more**, because that needs high confidence.

## What a real library showed, and what changed

| Finding | Cause | Change |
|---|---|---|
| Different shots of children at a festival grouped as near duplicates, with high confidence | Probably file names such as `20220408_101530.jpg` from an Android phone, which counted as downloads, so capture times were ignored. The names could not be checked from here | Two full-size photos with different times and different files are never copies, whatever their names. Android names are also recognised |
| Hashes and Vision see that two pictures are alike, not that they are the same | They describe the whole picture | Every candidate pair is laid over each other at 48 pixels. If any small area differs clearly, it is another shot |
| Cropped and captioned copies were missed | Their hashes differ too much | Vision finds the pair, and the overlay looks for one inside the other |

Cropped, captioned and strongly filtered copies are shown as *Possible match*, so you mark them yourself.

## Similar photos

| Vision distance up to | Pairs from one scene found | Unrelated pairs |
|---|---|---|
| 0.4 | 7.1% | 1 of 194,376 |
| **0.5, the default** | 20.5% | 2 of 194,376 |
| 0.6 | 39.8% | 4 of 194,376 |

The default is cautious: it misses many related shots, and rarely groups strangers. The scenes include large camera
movement, which makes them harder than a few shots of one pose.

**Any date.** By default only photos taken within an hour are compared. *Settings → Similar photos from any date* compares all of
them, up to a distance of 0.4, and labels the results *Possible match* at most. Of 844,350 unrelated pairs one came that close,
so in a library of 30,000 a few hundred wrong pairs are likely. It is off unless you turn it on.

## Categories

| Category | Found | Right when named, in this mix |
|---|---|---|
| Documents | 82.5% (47 of 57) | 82.5% |
| Food | 81.0% (47 of 58) | 85.5% |
| Nature | 78.9% (45 of 57) | 73.8% |
| Pets | 77.8% (49 of 63) | 98.0% |
| People | 73.5% (50 of 68) | 86.2% |
| Travel | 64.1% (41 of 64) | 93.2% |
| Receipts, drawn | 20 of 20 | |
| Receipts, real | 73.6% (39 of 53), 0 of 3 in version 2.0 | |
| Memes, family | Not measured | |

The receipt rule was chosen with all 53 receipts in view, so its figure is not an independent test. No other picture of
870 was called a receipt.

With about 60 pictures each, every figure can be off by some 10 points. **Do not use them in advertising.** The old rules
found 55% on average over the main categories, and the new ones about 75%. Categories never lead to a deletion, and you can correct them.

## Remaining limits

- Mirrored copies are missed.
- No real family photos, real bursts or real video pairs were tested.
- The limits for the overlay were not checked on photos from your phone. *Possible* groups deserve a look.
- Vision on an iPhone may give slightly different values from a Mac.

**Files.** `Thumbprint.swift`, `SimilaritySearch.swift`, `Grouping.swift`, `CaptureHeuristics.swift`, `Classification.swift`, `VideoSignature.swift`, `EvaluationTests.swift`, `EvaluationDump.swift`, `fetch_eval_data.py`.
