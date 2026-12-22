# Image and video quality

Also covers `IMAGE_RENDERING_FIX_REPORT.md`.

## 1. Blurry pictures

**Problem.** On a real iPhone, photos and videos of several megabytes looked blurred in lists, review and comparison.

**Cause.** With *Optimize iPhone Storage* on, the phone keeps only tiny copies of many items. v1.0.0 asked Photos for
thumbnails with the network off, received the tiny copy marked as degraded, treated it as final, and stretched it. All
views also shared one small size.

**Fix**

- Three sizes: grid, review and full screen. Each is worked out from the view's real pixels and the photo's shape.
- A degraded or too-small picture is shown only as a placeholder. A picture counts as final at 85% or more of the size asked for.
- Photos may fetch a preview from iCloud for what is on screen, on Wi-Fi and mobile data. *Settings → Sharp previews from iCloud* limits this, and Low Data Mode stops it.
- If the sharp picture can't be had, the view says why: in iCloud, offline or missing.
- Cache keys hold the item, its modification date, size, pixels and crop, so an edit never shows the old picture.

No sharpening filter is used.

**Files.** `ImagePipeline.swift`, `PhotoKitImageFetcher.swift`, `AssetImages.swift`, `NetworkPolicy.swift`, `ContactFrame.swift`.

**Tests**

| Test | Result |
|---|---|
| 13 unit tests: sizes, keys, degraded and tiny pictures, offline, sharing, cancelling, reuse, edits, cache limit | Passed |
| Simulator, a photo stored sideways: pixels asked for and received | Grid 432×576, review 576×768, full 2268×3024. All as asked |
| Simulator: 60 grid pictures and 12 review pictures | All sharp |

**Still open.** The cause fits the code and the screenshots from the phone, but the fix has not been seen there. A
simulator has no iCloud library, so fetching from iCloud was tested only with stand-ins.

## 2. Videos

**Problem.** Videos had one soft still, and review gave no sense of what was in them.

**Fix.** Sharp poster frames at the size of the view, five frames from the length of the video, and playback in place.

**Files.** `AssetImages.swift` (`VideoFrames`), `CompareView.swift`, `VideosView.swift`.

**Tests.** Simulator: 5 frames at 202×360 from a 720×1280 video, 6 of 6 posters sharp, playback opened. Not tested with
HDR, slow-motion or iCloud-only videos.
