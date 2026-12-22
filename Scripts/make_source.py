"""Writes the SideStore/AltStore source file for one release."""
import datetime, json, os, sys
ver, run, tag, repo, ipa = sys.argv[1:6]
icon = f"https://raw.githubusercontent.com/{repo}/main/PhotoWiseAI/Resources/Assets.xcassets/AppIcon.appiconset/icon.png"
app = {"name": "PhotoWise AI", "bundleIdentifier": "com.swiftlabslk.photowiseai", "developerName": "Swift Labs", "subtitle": "Tidy your photo library, privately",
       "localizedDescription": "Finds copies, similar shots, blurry photos and large videos on your iPhone. You decide what goes.", "iconURL": icon, "tintColor": "0B6E58", "category": "photo-video",
       "versions": [{"version": ver, "buildVersion": run, "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                     "downloadURL": f"https://github.com/{repo}/releases/download/{tag}/PhotoWiseAI.ipa", "size": os.path.getsize(ipa), "minOSVersion": "17.0"}],
       "appPermissions": {"entitlements": [], "privacy": {"NSPhotoLibraryUsageDescription": "Compares your photos on this iPhone to find copies and clutter."}}}
json.dump({"name": "PhotoWise AI", "identifier": "com.swiftlabslk.photowiseai.source", "iconURL": icon, "tintColor": "0B6E58", "apps": [app], "news": []}, open("altstore.json", "w"), indent=1)
