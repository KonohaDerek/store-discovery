# Store links

## Canonical format

Store Discovery uses one stable custom-scheme URI for sharing and app routing:

```text
store-discovery://store/<opaque-store-id>
```

`storeId` is the normalized backend identifier. It is encoded as one URI path
segment and is not a provider-specific URL.

## Runtime behavior

- The detail screen exposes a platform share action through `share_plus`.
- `app_links` reads the initial link and subsequent link events.
- A valid link opens the store detail screen and lets the API report a missing
  or stale store normally.
- Invalid schemes, hosts, paths, query parameters, and fragments are rejected
  with a user-facing message.
- The app does not persist incoming links or precise location data.

## Native registration

The committed runners register the custom scheme with the `app_links`
platform instructions:

- Android: `mobile/android/app/src/main/AndroidManifest.xml` has a `VIEW`
  intent filter with the `DEFAULT` and `BROWSABLE` categories for scheme
  `store-discovery` and host `store`.
- iOS: `mobile/ios/Runner/Info.plist` lists `store-discovery` under
  `CFBundleURLTypes`, with URL name `tw.konoha.storeDiscovery`.
- Both runners turn Flutter deep linking off (`flutter_deeplinking_enabled`
  on Android, `FlutterDeepLinkingEnabled` on iOS), so `app_links` receives the
  link instead of Flutter's router.

`scripts/mobile-runner-check.sh` fails when any of these registrations is
missing. The CI job `mobile-emulator` checks that
`store-discovery://store/sample-1` resolves to `tw.konoha.store_discovery`.

Open a link on a device or simulator to test it end to end:

```bash
adb shell am start -a android.intent.action.VIEW -d store-discovery://store/<id>
xcrun simctl openurl booted store-discovery://store/<id>
```

On Android, test both a cold start and a warm start. CI does not run these
commands.

Universal HTTPS links are intentionally deferred until a stable public domain
and its Apple association / Android asset files exist.
