# SynTrace Flutter

The Flutter client uses the existing SynTrace API, tenant authorization,
realtime hubs and integration endpoints. Android, iOS and Flutter Web share
the same deployment configuration.

## Local development and release

Flutter SDK version: see `ARG FLUTTER_VERSION` in the Dockerfile (CI uses it).
From this directory:

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
dart tool/deployment_oauth_smoke.dart
flutter build web --release --no-pub --dart-define=API_BASE_URL=/api
```

- Web defaults to the gateway's same-origin `/api` regardless of SPA route.
- Native debug defaults to `http://127.0.0.1:8081/api`; for the Android emulator,
  use `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8081/api`.
- Native release requires an explicit API URL. For example (replace the
  illustrative host):

  ```sh
  flutter build apk --release --dart-define=APP_ENV=production --dart-define=API_BASE_URL=https://api.example.com/api
  ```

- `APP_ENV`: `development` (default debug/profile), `staging`, or
  `production` (default release). Staging and production always require
  HTTPS. Development accepts HTTP only on loopback/emulator-local addresses.
  A local Docker web preview using HTTP must opt in with
  `SYNTRACE_FLUTTER_APP_ENV=development`. Android cleartext is enabled in
  debug only; physical devices should use HTTPS. Configure a reachable API;
  this flag does not start a backend or bypass CORS.
- SignalR uses the API gateway prefix; the ngrok bypass header is only added
  for recognized ngrok hostnames.
- Android release signing no longer defaults to the debug keystore.
  Copy `android/key.properties.example` to the gitignored
  `android/key.properties` and set the real keystore path, alias and
  credentials. Without them the release is unsigned and not installable.
  For a local QA-only release APK, explicitly set environment variable
  `SYNTRACE_ALLOW_DEBUG_RELEASE_SIGNING=1`; never distribute that APK as a
  production release. Confirm final application identifiers and signing
  certificates before public distribution.

## Jira and GitHub OAuth

Web uses `flutter-web`, continues in the same browser tab, and the backend
may resolve its existing legacy Flutter web callback configuration. Native
Android/iOS requests `flutter-mobile` only when a valid project-owned app-link
host is configured. Desktop users can connect through the web app.
The native integration button otherwise shows a configuration error; it
does not start an OAuth flow that would redirect users into the wrong client.
Callbacks are validated before starting a callback operation. Authorization
and ownership are still enforced by the backend, not by the callback URL.

### Enable native OAuth once a stable HTTPS host is available

1. Use a single real host (no scheme, port, path, or temporary placeholder).
   Set both server variables in the root `.env` for that host:
   `SYNTRACE_FLUTTER_MOBILE_JIRA_CALLBACK=https://<host>/jira/callback` and
   `SYNTRACE_FLUTTER_MOBILE_GITHUB_CALLBACK=https://<host>/github/callback`.
   Compose maps these to `OAuthFrontendRedirects__FlutterMobile__Jira` and
   `OAuthFrontendRedirects__FlutterMobile__GitHub`. Do not alter the
   provider's backend OAuth callback registration. Keep Flutter web
   callback variables pointing to the active web deployment.
2. Android: the Gradle build reads the same
   `--dart-define=OAUTH_APP_LINK_HOST=<host>` and sets verified HTTPS
   intent filters for exactly `/jira/callback` and `/github/callback`.
   Publish `https://<host>/.well-known/assetlinks.json` with
   relation `delegate_permission/common.handle_all_urls`, the actual
   application ID and SHA-256 certificate fingerprint for the signed build.
   Do not publish debug certificate fingerprints for a public release.
   The unconfigured build reserves only a nonresolvable .invalid hostname.
3. iOS: copy `ios/Flutter/OAuth.local.xcconfig.example` to
   `ios/Flutter/OAuth.local.xcconfig`, replace the illustrative hostname
   and enable Associated Domains for the actual app ID and provisioning
   profile. Publish `https://<host>/.well-known/apple-app-site-association`
   with the actual Apple Team ID and bundle ID, limiting paths to
   `/jira/callback` and `/github/callback`. Build with the identical Dart
   define; the Xcode build phase fails if the two host settings differ.
   The local xcconfig is gitignored; without it, OAuth entitlements are
   not enabled.
4. Build using the real API host and app-link host. Test signed Android
   and iOS builds on devices with verified association, both cold start and
   warm start, company and personal links, cancellation, expired sessions,
   multiple Jira sites, GitHub installation selection, and replay/invalid
   callbacks. Verify web separately. Until those checks pass, native OAuth
   cannot be considered deployed.

The domain association files must be served directly as JSON, without
login or SPA fallback. Their real signing identity values are deployment
inputs; they are intentionally not committed or guessed.

## Troubleshooting

If deployment config is missing or invalid, Flutter displays a startup
configuration screen rather than attempting authenticated network calls.
If the native OAuth domain isn't configured, use the web integration flow
until the build and backend have matching verified links. An invalid
callback offers a return to integrations; start a new OAuth attempt there.
