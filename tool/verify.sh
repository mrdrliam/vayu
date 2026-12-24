#!/bin/bash
# Apple Silicon test harness. The keypair lives only inside the test directory.
set -euo pipefail
cd "$(dirname "$0")/.."
flutter pub get
dart analyze
mkdir -p build/qa
D="$(cd build/qa; pwd)"
clang tool/probe.c mac/libXray.a -framework Security -framework CoreFoundation -framework SystemConfiguration -lresolv -o "$D/probe"
clang -Wall -Wextra -Werror -Wno-unused-function tool/tun_control.c -o "$D/tun_control"
"$D/tun_control"
clang -Wall -Wextra -Werror -c mac/Channel.c -o "$D/Channel.o"
swiftc -swift-version 5 mac/Tunnel.swift tool/TunnelTests.swift "$D/Channel.o" -o "$D/tun_swift"
"$D/tun_swift" "$D/tun-config.json"
python3 tool/tun_frames.py "$D/tun-config.json"
umask 077
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -config tool/local-cert.cnf -keyout "$D/tls-test.key" -out "$D/tls-test.crt" 2>"$D/cert.log"
trap 'rm -f "$D/tls-test.key"' EXIT
VAYU_TLS_TEST="$D" VAYU_PROBE="$D/probe" VAYU_SHOTS="$D" flutter test --no-pub -r expanded
PYTHONDONTWRITEBYTECODE=1 python3 tool/geo_routes.py
"$D/tun_swift" "$D/geo-tun.json" "$D/split-config.json"
python3 tool/tun_frames.py "$D/split-config.json"
PYTHONDONTWRITEBYTECODE=1 python3 tool/failover.py
