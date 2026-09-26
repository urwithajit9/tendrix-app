# Tendrix app

The Tendrix mobile app (iOS and Android), built with Flutter.

Part of **Tendrix**. The specification, development plan and decisions are in
the main repository: [https://github.com/urwithajit9/tendrix](https://github.com/urwithajit9/tendrix) (private).

## Status

Not started. Phase 4 — `docs/plan/phase-4-apps.md` (P4-T01…T09, T12). Development runs against the simulated hub (`devsim`) and a local Canopy from the main repository.

## Layout (planned)

```
tendrix-app/
├── lib/         Flutter app (Riverpod, go_router)
├── rust/        thin flutter_rust_bridge crate over tendrix-seed (validation, rule preview, Genome decode)
├── l10n/        ARB strings (English first, i18n-ready)
└── test/
```

## Stack

Flutter (iOS 16+, Android 10+), Riverpod, go_router, `flutter_rust_bridge`. API client generated from Canopy's OpenAPI. Spec: `docs/spec/08-apps.md`.

## Shared code

`rust/` depends on `tendrix-seed` from the main repository by tag (`core-vX.Y.Z`). Genome Dart types are generated from `genome/` at the same tag. Set `CARGO_NET_GIT_FETCH_WITH_CLI=true` for the private git dependency.
