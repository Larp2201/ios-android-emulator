# DroidLayer

An iPhone hub for Android apps: import APKs and browse them in a game-library-style grid. Each app shows its real icon, name, version and compatibility, and keeps its own launch settings.

**Status:** the hub is complete. The Android runtime that actually runs APKs is not built yet, so **Launch** opens the boot screen and explains that the engine is missing. The engine plugs in through `DroidLayer/Engine/AndroidEngine.swift` without UI changes.

## What it does

- Import APKs from Files, the share sheet or AirDrop (several at once). Re-importing the same package updates it and keeps its settings.
- Reads the APK's binary manifest and `resources.arsc` to get the name, version, min/target Android version and native ABIs.
- Extracts the launcher icon, including adaptive icons built from bitmap layers. Icons that are vector-only get a letter tile.
- Search, sorting (recently played, name, recently added) and large or small tiles.
- Per-app settings: resolution, frame-rate cap, RAM budget, floating back button.
- Warns about apps that contain no 64-bit ARM code, which could never run on an iPhone.

## Build the IPA with GitHub (no Mac needed)

1. Create a new GitHub repository and push this folder to its `main` branch.
2. GitHub Actions runs **Build IPA** automatically (or run it from the Actions tab).
3. When it finishes, the IPA is published as a release: https://github.com/Larp2201/ios-android-emulator/releases/latest
4. Sideload it with Sideloadly, AltStore or SideStore. They sign it with your Apple ID. A free Apple ID needs re-signing every 7 days.

## Build on a Mac

```sh
brew install xcodegen
xcodegen generate
open DroidLayer.xcodeproj
```

Pick your team under Signing & Capabilities and run it on your iPhone.

## Layout

| Folder | Contents |
|---|---|
| `DroidLayer/APK` | APK reader: binary XML, resource table, icon extraction |
| `DroidLayer/Model` | Library data and storage |
| `DroidLayer/Engine` | The engine protocol and the placeholder engine |
| `DroidLayer/Views` | SwiftUI screens |
| `DroidLayer/Theme` | Colours and shared styles |

Requires iOS 17 or later. Uses ZIPFoundation (MIT) to read APK archives.

By: Larpfx
