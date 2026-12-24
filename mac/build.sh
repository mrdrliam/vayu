#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
TARGET=lib/main.dart
ASSEMBLE=build/macos
B=build/release/Vayu.app/Contents
if [[ "${1:-}" == --loopback ]]; then
 TARGET=tool/loopback.dart
 ASSEMBLE=build/qa-assemble
 B=build/LoopCheck.app/Contents
fi
if [[ "${1:-}" != --link-only ]]; then
 flutter pub get
 flutter assemble -dTargetPlatform=darwin -dDarwinArchs=arm64 -dBuildMode=release -dTargetFile="$TARGET" --output="$ASSEMBLE" release_macos_bundle_flutter_assets
fi
mkdir -p "$B"/{MacOS,Frameworks,Resources}
for f in App FlutterMacOS; do
 ditto "$ASSEMBLE/$f.framework" "$B/Frameworks/$f.framework"
 codesign -fs - "$B/Frameworks/$f.framework"
done
cp mac/Info.plist "$B/"
if [[ -f mac/Vayu.icns ]]; then cp mac/Vayu.icns "$B/Resources/"; fi
A="$ASSEMBLE/vayu-native"
mkdir -p "$A"
clang -O2 -arch arm64 -mmacosx-version-min=13.0 -Wall -Wextra -Werror -c mac/Channel.c -o "$A/Channel.o"
clang -O2 -arch arm64 -mmacosx-version-min=13.0 -Wall -Wextra -Werror "$A/Channel.o" mac/TunHelper.c -o "$B/MacOS/VayuTun"
codesign -fs - "$B/MacOS/VayuTun"
digest=$(shasum -a 256 "$B/MacOS/VayuTun" | cut -d ' ' -f1)
printf 'let helperDigest = "%s"\n' "$digest" > "$A/HelperDigest.swift"
swiftc -swift-version 5 -target arm64-apple-macosx13.0 -O -F "$B/Frameworks" -framework FlutterMacOS -framework SystemConfiguration -lresolv -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' mac/main.swift mac/Update.swift apple/Core.swift apple/Vault.swift mac/Tunnel.swift mac/Proxy.swift "$A/HelperDigest.swift" "$A/Channel.o" mac/libXray.a -o "$B/MacOS/Vayu"
codesign -fs - "$(dirname "$B")"
codesign --verify --deep --strict "$(dirname "$B")"
