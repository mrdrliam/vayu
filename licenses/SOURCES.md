# Third-party components

Using unmodified upstream Xray-core and libXray v26.12.22. The matching source repositories and releases are linked below. The native builds were downloaded from the upstream libXray release and checked against the GitHub SHA-256 digests. Source changes to the native libraries were not made.

- [Xray-core source under MPL 2.0](https://github.com/XTLS/Xray-core/tree/v26.12.22)
- [libXray source under MIT](https://github.com/XTLS/libXray/tree/v26.12.22)
- [libXray official binaries](https://github.com/XTLS/libXray/releases/tag/v26.12.22)

```
7625550ef0fae72b5687caf4966bb85341fd0f040c70b51d1e3aadbaac300c00  libxray-android.zip
ad08b4efd2f47db48256fb65e0efa2d5b70ebfe6072cfc0f5273320d760c5de2  libxray-apple-cgo.zip
b398aafbd8949a1596fee9dd48fbea205e4d832b56e83a3eeea5c099a9b82470  android/app/libs/libXray.aar
dfe7d6550e7993dc394d35bee5533c36adb1c7f5f31299d56b4ff18863161be9  mac/libXray.a
```

The Flutter runtime, Google Fonts Manrope and Vazirmatn, and Lucide are distributed under their respective licenses. The versions of additional Dart packages are in pubspec.lock. Remember to review dependency notices and licensing for your own release build.

## Other target libraries

Windows and Linux use the same release of libXray. Archive digests for every target are pinned in [the native preparation script](../tool/native.py). The Windows build also uses [Wintun 0.14.1](https://www.wintun.net/). Its original license accompanies the DLL in the Windows bundle. Native archives are downloaded during setup.

## Icon subset

The Lucide glyphs and code points come from [lucide_icons_flutter 3.1.17](https://pub.dev/packages/lucide_icons_flutter/versions/3.1.17). Only the regular icons used in the UI are included. Run `python3 tool/icons.py <unpacked-package> <flutter-font-subset>` to regenerate the font and Dart constants. Both notices are in this directory.
