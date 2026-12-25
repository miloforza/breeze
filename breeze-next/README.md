# Breeze

The new Breeze, one Flutter app for Android, Android TV, Linux and Windows.

```sh
flutter pub get
flutter run -d linux     # or windows
flutter test
```

- `lib/src`: music, search, lyrics, radio, library and playback
- `lib/desktop`, `lib/android`: what each system needs
- `lib/ui`: screens for PC, phone and TV
- [packaging](packaging/README.md): Linux and Windows packages

Tests that need the network or a sound library are skipped unless
`BREEZE_RUN_LIVE=1` or `BREEZE_RUN_NATIVE=1` is set.
