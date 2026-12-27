# Tendrix app

The Tendrix mobile app (iOS and Android), built with Flutter.

Part of **Tendrix**. The specification, development plan and decisions are in
the main repository: [https://github.com/urwithajit9/tendrix](https://github.com/urwithajit9/tendrix).

## Status

Phase 4, `docs/plan/phase-4-apps.md`. The skeleton is in place (P4-T02): sign
in, create an account, ask for a password reset, the list of sites, sign out.
`rust/` holds the Seed bindings (P4-T01); they are not connected to Dart yet.

```sh
flutter pub get     # also generates lib/l10n from l10n/app_en.arb
flutter analyze
flutter test
CANOPY_URL=http://localhost:8080 flutter test test/live_canopy_test.dart   # against `make canopy-dev`
flutter run         # against `make canopy-dev` in ../tendrix, from the Android emulator
flutter run --dart-define=CANOPY_URL=http://192.168.1.20:8080   # from a phone
```

A release build needs `--dart-define=CANOPY_URL=https://...`; it refuses plain
HTTP.

## Layout

```
tendrix-app/
├── lib/
│   ├── api/     Canopy's REST API and the session rules
│   ├── auth/    sign-in state, secure token storage, the auth screens
│   ├── sites/   the list of sites
│   └── app.dart routes and theme
├── l10n/        ARB strings (English first)
├── rust/        flutter_rust_bridge crate over tendrix-seed
└── test/
```

## Stack

Flutter (iOS 16+, Android 10+), Riverpod, go_router, `flutter_rust_bridge`. Spec: `docs/spec/08-apps.md`.

## Shared code

`rust/` depends on `tendrix-seed` from the main repository by tag (`core-vX.Y.Z`). Genome Dart types are generated from `genome/` at the same tag. Set `CARGO_NET_GIT_FETCH_WITH_CLI=true` for the private git dependency.

## License

Apache License 2.0, see [LICENSE](LICENSE).
