# iOS build — Bet Movers & Packers

The iOS project is scaffolded and configured. It cannot be compiled on the Linux VPS because Apple’s toolchain (Xcode) only runs on macOS.

## What is ready

- Bundle ID: `com.feyadigital.movingops`
- Display name: `Bet Movers & Packers`
- Deployment target: iOS 15.0
- Bet launcher icons: all `AppIcon.appiconset` sizes
- Bet launch image: `LaunchImage.imageset`
- `Info.plist` permission strings:
  - Location while using / always (background tracking during a job)
  - Camera
  - Photo library read/write (receipts and bank screenshots)
- Background mode: `location`
- `ios/Podfile` with the Flutter pod helper
- iOS-aware GPS settings in `LocationTrackingService` (`AppleSettings` for background location)

## Build on a Mac

```bash
# 1. Requirements
#    macOS 13+, Xcode 15+, Xcode command-line tools, CocoaPods
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -runFirstLaunch

# 2. Dependencies
cd app
flutter pub get
cd ios && pod install --repo-update && cd ..

# 3. Open the workspace (not the .xcodeproj)
open ios/Runner.xcworkspace
```

In Xcode:

1. Select **Runner** → **Signing & Capabilities**.
2. Choose your **Team**.
3. Confirm the bundle ID `com.feyadigital.movingops` (or change it to your registered App ID).
4. Confirm **Background Modes → Location updates** is enabled.
5. Select a connected iPhone or **Any iOS Device (arm64)**.

Build the IPA from the terminal:

```bash
flutter build ipa --release \
  --dart-define=API_BASE_URL=https://moving-api.13.140.56.88.sslip.io \
  --dart-define=ENV=prod \
  --dart-define=APP_NAME='Bet Movers & Packers' \
  --dart-define=BRAND_PRIMARY='#26405A' \
  --dart-define=BRAND_ACCENT='#EB5529' \
  --dart-define=BRAND_POSITIVE='#236A5B' \
  --dart-define=BRAND_NEGATIVE='#D03A2A' \
  --dart-define=BRAND_PAPER='#F0E7DD'
```

Or use **Product → Archive** in Xcode, then **Distribute App**.

## App Store notes

- `ITSAppUsesNonExemptEncryption` is `false`; the app uses standard HTTPS only.
- Background location must be justified in App Store Connect: the driver shares the truck location only while an active job is running.
- Receipt and completion photos use the camera/photo library and need the permission prompts visible in `Info.plist`.
- The app’s API is HTTPS; no ATS exception is required.
- Test on a physical iPhone: map tiles, camera/gallery, background location, and the receipt upload.

## Unsupported on this VPS

`flutter build ios` is not available on Linux (the Flutter CLI on this machine exposes only Android/bundle targets). Do not expect an `.ipa` from the VPS; the iOS project is ready for a Mac.
