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

To build without Android Studio, configure signing below and run **Build Narrator APK** from main in GitHub Actions. Download and unzip the artifact from that run. The optional diagnostics variant installs alongside the standalone app.

### Android release signing

Local builds use a debug key. GitHub Actions signs the final APK with a persistent key and checks the package ID and certificate before uploading it. The signed app uses `com.example.narrator_mobile.release` and installs alongside older standalone builds. Enter your connections again and verify them before removing any older installation. Subsequent signed builds update the same app.

For a fork, generate a private PKCS12 keystore with alias `narrator` and the same password for the key and store. Keep an encrypted backup outside the repository. Set the Actions secrets `NARRATOR_KEYSTORE_BASE64` (base64 of the keystore) and `NARRATOR_KEYSTORE_PASSWORD`. Set the Actions variable `NARRATOR_CERT_SHA256` to the lowercase SHA-256 digest of the DER certificate without colons. Keep the same key for every release.

## First launch

Open **Settings → Connections**. Enter the [credentials](../README.md#connections) you want to use and save. No Cloudflare Worker or companion Mac is required. The app uses device secure storage. Read status changes write to the connected Notion data source.

## Mac preview

With Flutter and Xcode set up for macOS, run `flutter run -d macos` from this directory. To keep test credentials only in memory during a debug session, add `--dart-define=NARRATOR_SESSION_CREDENTIALS=true`. The [desktop Studio](../docs/mac.md) is a separate application.

## Native iPad build

The [iPad workflow](../.github/workflows/narrator-ipad.yml) builds and checks an **unsigned** iOS package. Installing it on a physical iPad requires Apple signing and provisioning. For a local device build, configure the Runner target in Xcode with your team and a unique bundle ID, then run Flutter against the connected device.

For the text-only Home Screen version with Google sign-in, follow the [iPad web guide](../narrator-ipad/README.md).
