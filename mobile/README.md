# Narrator for Android

The Flutter app reads AI Brief from Notion, fetches newsletters over Gmail IMAP and sends a selected issue to NVIDIA NIM for summarization. KittenTTS Nano and the word alignment model run on the device. Tap a word to move playback to that point. Timing is approximate.

Open **AI Newsletters → Load latest issues** to read public issues without Gmail. Tap **Open original** for the publisher page. If a card has only a preview, paste the issue text before choosing **Generate brief**. The resulting script supports local playback.

## Build the APK

Use a Flutter SDK with Dart 3.14 or compatible, a JDK and the Android SDK. The [Android workflow](../.github/workflows/narrator-android.yml) pins the toolchain used by CI. From the repository root, run

```sh
cd mobile
flutter pub get
flutter analyze lib test
flutter test
flutter build apk --release --target-platform android-arm64
```

The arm64 APK is at `mobile/build/app/outputs/flutter-apk/app-release.apk` relative to the repository root. For a connected phone, use `flutter devices` and `flutter run -d DEVICE_ID` instead.

To build without installing Android Studio, enable Actions in your fork and manually run **Build Narrator APK**. Download and unzip the artifact from that run. The optional diagnostics variant installs alongside the standalone app.

These builds use a debug signing key for sideloading. A new CI runner can generate a different key, preventing an in-place update. Uninstalling clears saved settings. Configure your own stable signing key and application ID before distributing builds.

## First launch

Open **Settings → Connections**. Enter the [credentials](../README.md#connections) you want to use and save. No Cloudflare Worker or companion Mac is required. The app uses device secure storage. Read status changes write to the connected Notion data source.

## Mac preview

With Flutter and Xcode set up for macOS, run `flutter run -d macos` from this directory. To keep test credentials only in memory during a debug session, add `--dart-define=NARRATOR_SESSION_CREDENTIALS=true`. The [desktop Studio](../docs/mac.md) is a separate application.

## Native iPad build

The [iPad workflow](../.github/workflows/narrator-ipad.yml) builds and checks an **unsigned** iOS package. Installing it on a physical iPad requires Apple signing and provisioning. For a local device build, configure the Runner target in Xcode with your team and a unique bundle ID, then run Flutter against the connected device.

For the text-only Home Screen version with Google sign-in, follow the [iPad web guide](../narrator-ipad/README.md).
