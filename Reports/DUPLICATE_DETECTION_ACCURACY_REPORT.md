# Duplicate and category accuracy

Also covers `DUPLICATE_ACCURACY.md`.

## How it was measured

- 1,300 pictures from Open Images V7 and generated screens: originals with 13 kinds of altered copies, plus unrelated pictures
- 160 frames from real scenes, to act as different shots of one moment
- Fingerprints made with Apple's Vision on a Mac, matched by the app's own code
- Thresholds were chosen on one half. **All figures below are from the other half**, with the default setting

These are public pictures, not your library. Exact duplicates use SHA-256 and need no estimate.

## Near duplicates: are copies found?

| Copy | Found (of 105) |
|---|---|
| Resized to 50% or 25% | 100% |
| Compressed again, JPEG 50 or 20 | 99.0% |
| Sent through a chat (smaller and compressed) | 99.0% |
| Brighter, or black and white | 99.0% |
| Warmer colours | 96.2% |
| Cropped by 5% | 75.2% |
| Cropped by 10% | 13.3% |
| With a caption added | 38.1% |
| Cropped by 25%, or mirrored | 0% |

| Overall, without the caption, 25% crop and mirrored copies | |
|---|---|
| Recall | 88.0% (924 of 1,050, 95% interval 85.9 to 89.8) |
| Missed copies (false negatives) | 12.0%, nearly all of them crops |
| Precision | 99.1% (924 of 932, 95% interval 98.3 to 99.6) |

## Near duplicates: are different pictures mixed up?

| Pair | Wrongly matched |
|---|---|
| Unrelated pictures | 0 of 194,376 |
| Different screenshots | 0 of 780 |
| Different shots of one scene | 8 of 771 (1.0%) |

The precision above depends on this mix. A library with many posed shots sent through chats would have more mistakes.

**The 1% matters.** It is a worst case: the test hides capture times, as chats do. For camera photos the app also uses the
time, and never calls two shots with different times duplicates. All 8 wrong pairs had *High confidence*, none *Very high*
(336 of 964 true copies had that). The test pictures have no original file sizes, which the app also checks, so how many of
the 8 it would lower to *Possible* is unknown. **This is why nothing is marked without a tap, and why pairs are shown side by side.**

## Changes this led to

| Finding | Change |
|---|---|
| Same-size pictures from chats could be two shots | Labelled *Possible* if the file sizes differ by more than 3%, unless Vision finds them almost equal |
| A high score is not certainty | *Keep recommended* marks photos only in groups with high confidence or better. In the rest you tap each photo |
| Videos were matched by one still | Five frames and the length must match. Two videos with the same opening are no longer matched |
| Tiny local copies gave weak evidence | Never more than *Possible* |

## Similar photos

| Vision distance up to | Pairs from one scene found | Unrelated pairs |
|---|---|---|
| 0.4 | 7.1% | 1 of 194,376 |
| **0.5, the default** | 20.5% | 2 of 194,376 |
| 0.6 | 39.8% | 4 of 194,376 |

The default is cautious: it misses many related shots, and rarely groups strangers. The scenes include large camera
movement, which makes them harder than a few shots of one pose.

**The one-hour limit stays.** Without it, a 30,000-item library has 450 million pairs, and 2 wrong in 194,376 would become
thousands. A search across all dates could be a separate, optional mode. It isn't built.

## Categories

| Category | Found | Right when named, in this mix |
|---|---|---|
| Documents | 82.5% (47 of 57) | 92.2% |
| Food | 81.0% (47 of 58) | 87.0% |
| Nature | 78.9% (45 of 57) | 73.8% |
| Pets | 77.8% (49 of 63) | 98.0% |
| People | 73.5% (50 of 68) | 86.2% |
| Travel | 64.1% (41 of 64) | 93.2% |
| Receipts, drawn | 20 of 20 | |
| Receipts, real | **0 of 3**, all filed as documents | |
| Memes, family | Not measured | |

With about 60 pictures each, every figure can be off by some 10 points. **Do not use them in advertising.** The old rules
found 55% on average over the main categories, and the new ones about 75%. Categories never lead to a deletion, and you can correct them.

## Remaining limits

- Copies cropped by 10% or more, captioned or mirrored are mostly missed.
- No real family photos, real bursts or real video pairs were tested.
- Vision on an iPhone may give slightly different values from a Mac.

**Files.** `Grouping.swift`, `VideoSignature.swift`, `Recommendation.swift`, `Classification.swift`, `EvaluationTests.swift`, `EvaluationDump.swift`, `fetch_eval_data.py`.
