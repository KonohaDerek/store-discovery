# Mobile

iOS/Android Flutter client workspace. The Android runner is in `android/` and
the iOS runner is in `ios/`. Both are committed, so CI builds what the
repository ships.

Flutter 3.47.6, JDK 17, and the Android SDK are pinned in
`.devcontainer/Dockerfile`. Do not install project SDKs on the Mac host. The
Mac host only supplies Xcode, plus Flutter, for iOS simulator, build, signing,
and distribution work.

Set `API_BASE_URL` with `--dart-define` when running the app. For the Android
emulator, use the host alias `http://10.0.2.2:5000/api/v1`.

The app requests device location only after the user taps `Use my location`.
If permission or location services are unavailable, the manual area field
remains available.

The core flow supports Traditional Chinese (`zh_TW`) with English as the
fallback locale. Search results and error states include screen-reader labels.

Store details can be shared with the canonical URI
`store-discovery://store/<store-id>`. The app accepts the same URI when opened
from an installed-app link and shows a recoverable error for invalid or
unavailable store links. See [docs/deep-links.md](../docs/deep-links.md).

Store detail pages use `google_maps_flutter` for the provider map when valid
coordinates are available. The Google Maps SDK supplies its required map
attribution UI. The `navigationTarget` supplied by the API is handed off
to the platform's external navigation app through `url_launcher`. Stores with
missing or invalid coordinates keep the detail page usable and show a map
fallback instead.

## Platform registrations

| Registration | Android | iOS |
| --- | --- | --- |
| App ID | `tw.konoha.store_discovery` | `tw.konoha.storeDiscovery` |
| Network | `INTERNET` permission | No entry |
| Location | `ACCESS_COARSE_LOCATION` and `ACCESS_FINE_LOCATION` | `NSLocationWhenInUseUsageDescription`, zh-TW first |
| Store link | `VIEW` intent filter for `store-discovery://store` | `store-discovery` in `CFBundleURLTypes` |
| Flutter deep linking | `flutter_deeplinking_enabled` is `false` | `FlutterDeepLinkingEnabled` is `false` |
| Maps key | `com.google.android.geo.API_KEY` from `MAPS_API_KEY` | `GMSApiKey` from `MAPS_API_KEY`, passed to `GMSServices` in `AppDelegate.swift` |

Android registrations are in `android/app/src/main/AndroidManifest.xml` and
`android/app/build.gradle.kts`. iOS registrations are in
`ios/Runner/Info.plist`. Flutter deep linking is off so that `app_links`
receives the store link.

## Maps API key

No key is committed. Without a key, both apps build and run, and the map area
shows no tiles. On iOS, `AppDelegate.swift` passes a placeholder when the key
is empty, because the Maps SDK throws `GMSServicesException` on an empty key
when a map opens. CI proves this path with `integration_test/store_map_test.dart`.

- Android: set the `MAPS_API_KEY` environment variable when you build. Gradle
  writes it into the manifest.

  ```bash
  MAPS_API_KEY=<restricted-android-key> flutter build apk --debug
  ```

  `docker compose run` does not forward host variables. Pass the key with
  `docker compose run --rm -e MAPS_API_KEY workspace ...`.

- iOS: copy `ios/Flutter/Secrets.xcconfig.example` to
  `ios/Flutter/Secrets.xcconfig` and set `MAPS_API_KEY`. Git ignores
  `Secrets.xcconfig`.
- CI: `publish-delivery.yml` passes the repository secret
  `STORE_DISCOVERY_MAPS_API_KEY` to the published debug APK build. The secret
  may be empty. The key is compiled into the APK on the GitHub Release, so it
  is public client config that anyone can extract. Restrict it to the Maps SDK
  for Android and cap its quota. That APK is signed with the CI runner's
  throwaway debug key, so a key restricted by signing SHA-1 will not match
  until release signing exists.

## Build in the DevContainer

The image is linux/amd64, so it runs under Rosetta on Apple Silicon. Run
commands from the repository root with `docker compose run`:

```bash
docker compose run --rm workspace bash -lc 'cd /workspace/mobile && flutter pub get'
docker compose run --rm workspace bash -lc 'cd /workspace/mobile && flutter build apk --debug'
docker compose run --rm workspace bash -lc /workspace/scripts/mobile-runner-check.sh
```

Named volumes keep the pub cache, the Gradle caches and wrapper, and the
debug keystore in `~/.android` between containers. A
cold debug APK build took about 5m36s on an Apple Silicon Mac. A rebuild with
warm caches took about 1m12s. Under Rosetta, the Dart VM sometimes aborts with
`Unexpected EINTR`. Run the same command again.

`scripts/mobile-runner-check.sh` reads the manifest out of the built APK and
reads `ios/Runner/Info.plist`. It fails with a named reason when a
registration in the table above is missing. Set `MAPS_API_KEY` to the key the
APK was built with to also check that the key reached the manifest.

## Checks

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

The deterministic discovery smoke test can be run without provider credentials:

```bash
flutter test test/discovery_smoke_test.dart
```

The integration tests start the real app on a device. `app_launch_test.dart`
runs `main()`, and `store_map_test.dart` shows a store map. They need a running
emulator or a connected device, so they do not run in the DevContainer:

```bash
flutter test integration_test
```

CI runs them in the `mobile-emulator` job on an API 34 Android emulator. The
same job checks that `store-discovery://store/sample-1` resolves to the app.
The `mobile-ios` job compiles the iOS app for the simulator with
`flutter build ios --simulator --no-codesign`, boots an iPhone simulator, and
runs every integration test on it. `store_map_test.dart` shows a store map
with no Maps key on both platforms and fails if the app crashes.

## Checks that need a device

CI does not cover these. Run them on a simulator, emulator, or device before a
release:

- iOS simulator: `xcrun simctl openurl booted store-discovery://store/<id>`
  opens the detail page.
- Android: the store link opens the detail page on cold start and on warm
  start.
  `adb shell am start -a android.intent.action.VIEW -d store-discovery://store/<id>`
- Location on both platforms: grant, deny, and the manual area fallback.
- Map tiles render with a real restricted key on Android and iOS.
- The navigation hand-off opens the external Maps app.
