# Real-device test plan

**Status: pending.** Only v1.0.0 has run on a physical iPhone.

## Rules

- For deletion, use only the drawn test photos. *Settings → Device check → Add test photos* adds 13, dated January 2020, in the album *PhotoWise Test*.
- Never practise on the only copy of something you care about.
- With iCloud Photos on, a deletion reaches your other devices too.

## Part 1: 15 minutes

| # | Do | Expect | Result |
|---|---|---|---|
| 1 | Install 2.1.0 over 2.0.0 and open it | A new check starts. Earlier marks and category corrections are kept | |
| 2 | Open *Near duplicates* and *Duplicate videos* on mobile data | Pictures become sharp within a few seconds | |
| 3 | Turn on Airplane Mode and open an old photo | It says that it is offline. It isn't called missing or broken | |
| 4 | Compare the photo total with the Photos app | Same total. PhotoWise lists screenshots apart in Storage | |
| 5 | Device check → 1,000 → Start, then *Share result* | A text with numbers only | |

## Part 2: deletion, test photos only

| # | Do | Expect | Result |
|---|---|---|---|
| 6 | Add test photos, then scan | The pairs show under *Exact duplicates* | |
| 7 | Mark one, *Review & delete*, then tap *Don't Allow* | Nothing is deleted | |
| 8 | Again, and tap *Delete* | "1 item deleted, confirmed with your photo library" | |
| 9 | Photos → Recently Deleted | The item is there. Recover it, scan, and it is back | |
| 10 | Mark a test photo, edit it in Photos, return and delete | It is left out, or the app says that the plan changed | |

## Part 3: access and interruptions

| # | Do | Expect | Result |
|---|---|---|---|
| 11 | iOS Settings → PhotoWise → Limited, pick 5 photos | A notice on Home. The scan never claims the whole library | |
| 12 | Set access to None | One clear screen with a button to Settings | |
| 13 | Close the app from the app switcher during a scan, then reopen | The scan carries on from where it was | |
| 14 | Take a photo during a scan | It is included | |
| 15 | Switch to another app for 10 minutes during a scan | The scan carries on when you return | |
| 16 | Leave the phone charging and locked overnight, with *Scan while charging* on | iOS may run a scan. It isn't guaranteed | |
| 17 | Scan with under 1 GB free | A clear message, no crash | |

### Automatic backup

- [ ] Install on Windows 11, and see what SmartScreen and the firewall ask
- [ ] Scan the code with the Camera; local network prompt; connected
- [ ] First backup of all large videos with the app open; note speed
- [ ] Shortcuts automation: leave the Wi-Fi, come back with the phone locked in a pocket
- [ ] iOS 27: progress on the Lock Screen, and a run of more than 30 seconds
- [ ] An original that is only in iCloud
- [ ] A video over 4 GB
- [ ] Turn the Wi-Fi off half way, then on again
- [ ] Restart the router so that the computer gets a new address

### Copy to a computer

| # | Do | Expect | Result |
|---|---|---|---|
| 18 | Copy 3 videos to a Windows computer and open the ZIP there | They play, with the right names and dates | |
| 19 | Copy a video over 1 GB, and one that is only in iCloud | Both play on the computer | |
| 20 | Lock the phone halfway | The browser reports a failure, and *Try the rest again* works | |

## Part 4: speed

Unplug the phone, keep the app on screen, note the battery level, and run Device check with 1,000, 10,000 and All.
The result holds duration, peak memory, processor time, heat, battery and index size. The numbers go into
[PERFORMANCE_BENCHMARK_REPORT.md](PERFORMANCE_BENCHMARK_REPORT.md).
A library with fewer than 30,000 items cannot confirm the 30,000 target. The report must then give the real number.
