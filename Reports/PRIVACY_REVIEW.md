# Privacy review

Checked in the code and in the published IPA.

| Question | Answer | Checked by |
|---|---|---|
| Are photos or data sent anywhere? | No. The app has no server and no networking code of its own | Code search. The only web addresses in the app are Google Photos pages and help |
| Ads, analytics, tracking, outside AI? | None. No third-party code | No dependencies in `project.yml` |
| What does it use the internet for? | Photos may fetch previews from the user's own iCloud | `NetworkPolicy.swift` |
| Accounts or passwords? | None | |
| What is saved? | Identifiers, dates, sizes, fingerprints, scores, categories and decisions. No pictures, places or recognised text | Index schema |
| Is it backed up? | No. The index is excluded and encrypted by iOS | `AppEnvironment.swift` |
| Can it be erased? | Settings → Erase PhotoWise's index | |
| What does *Share result* share? | Numbers from the device check, and only by tapping it | `DeviceCheck.swift` |

**App Store answer:** *Data Not Collected*. **Tracking:** no.
**Required-reason APIs:** UserDefaults (CA92.1), disk space (85F4.1), both in the privacy manifest.

**Changed in V2.** v1.0.0 used the network only on a tap. V2 also lets Photos fetch previews for what is on screen, and on
Wi-Fi during a scan. The privacy page, settings and documents say so, and it can be turned off.

**To do before the App Store:** put the privacy policy on a public web address.

The accuracy tests used public pictures from Open Images. No user's photos were used, and those pictures aren't in the repository.
