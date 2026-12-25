# libmpv for Windows

`windows/CMakeLists.txt` ships the `libmpv-2.dll` from this archive in place of
the one that comes with `media_kit_libs_windows_video`, which was built without
the sound filters the equalizer needs.

- File: `mpv-dev-lgpl-x86_64-20261224-git-af4a2cd749.7z`
- From: https://github.com/zhongfly/mpv-winbuild/releases/tag/2026-12-24-af4a2cd749
  (builds there are deleted after about a month, so this copy is the source)
- SHA-256: `5ab4db003d5f4b36f51c73ca6260df5b7f84de719239f05c30d5dd7b860dd51a`
- mpv v0.42.0-303-gaf4a2cd74, LGPL version

For another one, change the file and both values in `CMakeLists.txt`, then run
`test/eq_native_test.dart` and `test/moving_cover_native_test.dart` on Windows.
