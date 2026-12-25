# App Store readiness

**Nothing has been uploaded.** That needs your go-ahead and your Apple Developer membership to be active.

| Item | State |
|---|---|
| App icon | Done, 1024 px |
| Permission text | Done. Says why, and that only confirmed items are deleted |
| Privacy manifest | Done. *Data Not Collected*, two required-reason APIs |
| Encryption question | Answered in the build: no non-exempt encryption |
| Name, description, keywords | Draft in `AppStore/listing.md` |
| Support page | Written, `site/support.html`. **Needs GitHub Pages turned on, and a support email** |
| Privacy policy | Written, `site/privacy.html`. **Needs GitHub Pages turned on** |
| TestFlight notes | Draft in `AppStore/testflight-notes.md` |
| Screenshots | Simulator pictures only. **Take the final ones on an iPhone, using photos you may publish** |
| Devices | iPhone and iPad, iOS 17 or later. The store wants iPad screenshots too |
| Signing | The *TestFlight* workflow signs and uploads. **It needs four secrets, below** |
| Test on an iPhone | **Pending**, see [REAL_DEVICE_TEST_PLAN.md](REAL_DEVICE_TEST_PLAN.md) |

## Points a reviewer may raise

- **"AI" in the name.** The app uses Apple's on-device Vision models. The listing gives no accuracy percentages.
- **File sizes** are read through an undocumented PhotoKit key, `fileSize`. Many apps do this, but it could be questioned. If it is missing, the app shows an estimate.
- **Google Photos** is mentioned only as a link and a checklist, not as an integration.

- **Local web server.** The review notes explain it. It is off unless its screen is open.

## Steps when you are ready

1. Sign in to App Store Connect, register the App ID `com.swiftlabslk.photowiseai` and create the app.
2. Under Users and Access → Integrations, create an API key with the *Admin* role. Xcode's cloud signing needs that role.
3. In the GitHub repository, under Settings → Secrets and variables → Actions, add `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8`.
4. Under Settings → Pages, choose *GitHub Actions*, then run the *Site* workflow.
5. Run the *TestFlight* workflow. **It has never run, because the secrets are not there yet.**
