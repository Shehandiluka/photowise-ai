# App Store readiness

**Nothing has been uploaded.** That needs your go-ahead and your Apple Developer membership to be active.

| Item | State |
|---|---|
| App icon | Done, 1024 px |
| Permission text | Done. Says why, and that only confirmed items are deleted |
| Privacy manifest | Done. *Data Not Collected*, two required-reason APIs |
| Encryption question | Answered in the build: no non-exempt encryption |
| Name, description, keywords | Draft in `AppStore/listing.md` |
| Support page | Draft in `AppStore/support.md`. **Needs a web address and a support email** |
| Privacy policy | Text in `PRIVACY.md`. **Needs a web address** |
| TestFlight notes | Draft in `AppStore/testflight-notes.md` |
| Screenshots | Simulator pictures only. **Take the final ones on an iPhone, using photos you may publish** |
| Devices | iPhone only, iOS 17 or later |
| Signing | The build has an ad-hoc signature for side-loading. **An App Store build needs your team** |
| Test on an iPhone | **Pending**, see [REAL_DEVICE_TEST_PLAN.md](REAL_DEVICE_TEST_PLAN.md) |

## Points a reviewer may raise

- **"AI" in the name.** The app uses Apple's on-device Vision models. The listing gives no accuracy percentages.
- **File sizes** are read through an undocumented PhotoKit key, `fileSize`. Many apps do this, but it could be questioned. If it is missing, the app shows an estimate.
- **Google Photos** is mentioned only as a link and a checklist, not as an integration.

## Steps when you are ready

1. Finish parts 1 to 3 of the device test plan.
2. Register the App ID `com.swiftlabslk.photowiseai`. No capabilities are needed.
3. Create the app in App Store Connect, and an API key for uploads.
4. Put the privacy policy and support page online.
5. Say that you want an upload to TestFlight. The signed build step is added then.
