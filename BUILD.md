# Build

Needs a Mac with Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen). `project.yml` is the source of the Xcode project.

```sh
brew install xcodegen
xcodegen generate
open PhotoWiseAI.xcodeproj
```

Without a Mac, push to `main`. GitHub Actions builds, tests and publishes an ad-hoc signed IPA under Releases.

**SideStore source:** `https://github.com/Shehandiluka/photowise-ai/releases/download/photowise-latest/altstore.json`

## TestFlight and the App Store

1. In the Apple Developer portal, register the App ID `com.swiftlabslk.photowiseai`. No special capabilities are needed.
2. In App Store Connect, create the app with that bundle ID.
3. Create an App Store Connect API key, and add it with the Team ID to the repository's Actions secrets.
4. Add a signed archive and upload step to the workflow. It is not there yet, because it cannot be tested without the account.
5. Texts are in `AppStore/`, and the checklist is in `Reports/APP_STORE_READINESS.md`.
