# Photo library access: audit

**Result.** PhotoWise reaches photos only through Apple's PhotoKit. It has never used iCloud directly, has no iCloud
login, and asks for no iCloud permission. What was wrong was how it treated items whose originals are in iCloud.

## How it works

1. iOS asks for access. *Full* and *Limited* both work, and *None* gives one screen that explains how to turn it on.
2. The scan lists every item the app may see, wherever the original is.
3. It works on previews of 512 pixels. Originals are not downloaded for a scan.
4. If the phone has only a tiny copy, Photos may fetch a preview, on Wi-Fi.
5. An original is downloaded only when you ask for it, with *Compare originals* or by playing a video.

## Found and changed

| Problem in v1.0.0 | Now |
|---|---|
| The network was off for thumbnails, so items in iCloud looked blurry | Previews are fetched for what is on screen. [Details](IMAGE_VIDEO_QUALITY_FIX_REPORT.md) |
| Nothing showed where originals were | *On this iPhone* and *In iCloud only* in Storage and in each item's details |
| No progress or retry | A status line while previews arrive, and a retry on the item |
| An item in iCloud could end up as "skipped" | It is judged on its tiny copy, never called missing or broken, and checked again when previews can be fetched |
| Limited access was easy to miss | A notice on Home, a page in Settings to pick more photos, and scans that never claim the whole library |
| A briefly empty library erased the index | The index is kept |

## Deleting

The app asks PhotoKit to delete, iOS asks you, and the app then checks that the item is gone. The delete sheet says that
with iCloud Photos on, the item is also removed from your other Apple devices, and that in an iCloud Shared Library it
disappears for everyone.

## Limits set by Apple

- PhotoKit doesn't say where an original is, or how full iCloud is. The first is worked out, the second isn't shown.
- Shared albums, and hidden albums locked with Face ID, aren't listed.
- Apps can't open or empty Recently Deleted.
