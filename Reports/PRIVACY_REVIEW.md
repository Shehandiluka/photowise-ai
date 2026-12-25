# Privacy review

Checked in the code and in the published IPA.

| Question | Answer | Checked by |
|---|---|---|
| Are photos or data sent anywhere? | Only to your own computer, when you open *Copy to a computer* and enter the code there. Nothing goes to Swift Labs or anyone else. *Automatic backup* sends large videos to the one computer the user paired | Code search. The only web addresses in the app are Google Photos pages and help |
| Ads, analytics, tracking, outside AI? | None. No third-party code | No dependencies in `project.yml` |
| What does it use the internet for? | Photos may fetch previews from the user's own iCloud | `NetworkPolicy.swift` |
| Accounts or passwords? | None | |
| What is saved? | Identifiers, dates, sizes, fingerprints, scores, categories, decisions, what was sent to a computer, and a grey copy 48 pixels wide. No places, file names or recognised text | Index schema |
| Is it backed up? | No. The index is excluded and encrypted by iOS | `AppEnvironment.swift` |
| Can it be erased? | Settings → Erase PhotoWise's index | |
| What does *Share result* share? | Numbers from the device check, and only by tapping it | `DeviceCheck.swift` |

**App Store answer:** *Data Not Collected*. **Tracking:** no.
**Required-reason APIs:** UserDefaults (CA92.1), disk space (85F4.1), both in the privacy manifest.

**Changed in V2.** v1.0.0 used the network only on a tap. V2 also lets Photos fetch previews for what is on screen, and on
Wi-Fi during a scan. The privacy page, settings and documents say so, and it can be turned off.

**New in 2.1.** The 48-pixel copies, and a small web server that runs only while its screen is open. iOS may ask for access to the local network.

The accuracy tests used public pictures from Open Images. No user's photos were used, and those pictures aren't in the repository.

**New in 2.2.** *Automatic backup* runs without a tap once it is set up. It is off until a computer is paired, sends only videos of 100 MB or more, only on Wi-Fi, only to that computer, and encrypted. Hidden videos are left out.
