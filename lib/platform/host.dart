import 'dart:io';

enum AppHost {
  android,
  ios,
  macOS,
  windows,
  linux;

  bool get mobile => this == android || this == ios;
  bool get worker => this == windows || this == linux;
  bool get systemProxy => this == macOS;
  bool get exclusions => this == android;

  static AppHost detect() {
    if (Platform.isAndroid) return android;
    if (Platform.isIOS) return ios;
    if (Platform.isMacOS) return macOS;
    if (Platform.isWindows) return windows;
    if (Platform.isLinux) return linux;
    throw UnsupportedError('This build needs a native Vayu host');
  }
}
