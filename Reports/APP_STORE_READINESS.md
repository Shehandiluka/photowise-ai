# App Store readiness

**2.1.0 (1011) was uploaded to TestFlight on 25 December 2026.** Nothing has been submitted for App Review.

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
| Signing | Done by the *TestFlight (other apps)* workflow in the `swiftakuru` repository, with `photowise` as the app |
| Test on an iPhone | **Pending**, see [REAL_DEVICE_TEST_PLAN.md](REAL_DEVICE_TEST_PLAN.md) |

## Points a reviewer may raise

- **"AI" in the name.** The app uses Apple's on-device Vision models. The listing gives no accuracy percentages.
- **File sizes** are read through an undocumented PhotoKit key, `fileSize`. Many apps do this, but it could be questioned. If it is missing, the app shows an estimate.
- **Google Photos** is mentioned only as a link and a checklist, not as an integration.

- **Local web server.** The review notes explain it. It is off unless its screen is open.

## Next steps

1. Test on an iPhone, parts 1 to 3 of the device test plan.
2. Turn on GitHub Pages for this repository (Settings → Pages → GitHub Actions) and run the *Site* workflow, for the privacy policy and support pages.
3. Fill in the store page from `AppStore/listing.md`, the age rating, the privacy answers and the screenshots.
4. Submit for review.

For another TestFlight build: in `swiftakuru`, run *TestFlight (other apps)* with `photowise`. It builds the `main` branch of this repository.
