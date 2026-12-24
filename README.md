# Vayu

[راهنمای فارسی](Guide-fa.md) · [Android APKs](https://github.com/mrdrliam/vayu/actions/workflows/android.yml) · [Desktop builds](https://github.com/mrdrliam/vayu/actions/workflows/desktop.yml) · [Third-party notices](licenses/)

Vayu is a Persian-first Flutter client for Xray with English support. It imports subscriptions and individual profiles, measures HTTPS reachability through the selected outbounds, and can try alternative routes when the first connection fails.

![Vayu desktop with sample profiles](docs/desktop.png)

## Platforms in 0.7

| Target | Proxy | TUN | Verification |
| --- | --- | --- | --- |
| Android 8+ ARM64 | Local HTTP and SOCKS5 service | Android VPN service with app allow and bypass lists | Emulator transfer checks |
| macOS 13+ Apple Silicon | Local or optional system SOCKS | Experimental utun helper | Proxy transfers, synthetic TUN frames and conflict detection |
| iOS 15+ | Foreground only | Packet Tunnel extension | Unsigned device build, no device verification |
| Windows x64 | Local HTTP and SOCKS5 | Wintun, administrator rights required | Local HTTP and SOCKS5 transfers in CI |
| Linux x64 | Local HTTP and SOCKS5 | Requires /dev/net/tun and CAP_NET_ADMIN | Local HTTP and SOCKS5 transfers in CI |

Windows and Linux use a separate worker. The GUI passes requests over anonymous pipes. Configurations are never placed on the command line. The worker loads the bundled Xray library, closes the core after an orderly GUI exit and does not elevate itself. TUN uses Xray's automatic routing and outbound interface selection. Use Proxy when system routing rights are unavailable. Do not grant capabilities to a binary in a user-writable directory. Linux requires a working Secret Service keyring. Windows uses per-user DPAPI. Neither desktop TUN path has been verified on a real network.

On iOS sign the Runner and PacketTunnel targets with your own team and matching Network Extensions provisioning profiles. Use unique bundle identifiers for both. Vayu sends the selected configuration in memory at connection time. The tunnel uses the public NEPacketTunnelFlow API with a datagram pair, so no private file descriptor lookup is needed. Start sessions inside the app. The local proxy can pause when iOS suspends the host app.

## Start here

On first launch Vayu fetches the [configured public subscription](https://sub.vlessfo.ru/vlessforu/working_configs.txt). The repository contains this URL, with no downloaded profiles or personal account data. The feed is removable. The feed host and individual relays can observe your IP address. Review your provider before connecting or testing, especially with sensitive traffic.

Choose TUN or Proxy on Home or in Settings before connecting. Disconnect before changing modes. The selection is saved locally. Both modes support manual selection, per-server checks and Smart connect.

- Android 8 or later on ARM64 starts in TUN. Android asks for consent to start the VPN. IPv4 and IPv6 routes are captured via VpnService. App exclusions and the resolver setting apply in TUN. Initial endpoint resolution can occur outside the tunnel. Proxy starts a separate foreground service and never calls VpnService.prepare. Its ongoing notification has a Disconnect action.
- Apple Silicon with macOS 13 or later starts in Proxy. Quit the previous build before upgrading. The ad hoc signature may prompt for access to the existing Keychain item.
- Proxy accepts SOCKS5 and HTTP on the same loopback port, `127.0.0.1:10808`. Point compatible applications at it. Proxy DNS in those applications where supported. Any local app can use this unauthenticated listener. The optional macOS system proxy switch sets SOCKS only for the primary IPv4 network service. It refuses existing enabled proxies. The recovery banner restores the previous settings after an unclean exit if Vayu still owns that endpoint.
- Mac TUN is experimental. The app performs read-only IPv4 and IPv6 route lookups for documentation addresses and refuses conflicts with another tunnel. The selected relay is resolved before changing routes and its sockets are bound to the current physical uplink. A macOS administrator authorization prompt allows a short-lived helper to create a fresh utun device, pass its descriptor to the app, and add interface-bound routes after the core is ready. Xray runs as the signed-in user. The helper gets no profile, secrets or custom routing instructions. It has no persistent service or install step. It is signed, pinned by the build and staged in a temporary directory for each approved run. After setup the helper exits. The lifetime of the interface and its routes follows the open descriptor. Startup checks the selected routes again. Disconnect closes the Xray instance. A change of primary interface detected by session polling stops the tunnel.
- Mac tunnel DNS handles TCP and UDP port 53 traffic that reaches the TUN interface. An ISP resolver can time out when accessed from a remote relay. In Automatic mode Xray resolves A and AAAA through the selected relay using DNS over HTTPS with Cloudflare first and Google as fallback. Each resolver can see the names sent to it. Choose one provider to restrict lookups to it, or select Unchanged before connecting to keep original destinations. Xray returns empty answers for other DNS record types in these DoH modes. Use Unchanged for custom DNS records or private zones.
- Disconnect before switching networks. Mac TUN leaves system DNS settings intact. Scoped or local resolvers, application-specific encrypted DNS and more specific routes can bypass the DNS handler. The app has no kill switch and cannot guarantee leak protection. The active outbound check tests Xray reachability, not every application's routing.
- Local Android builds use a development signing key by default. The Mac bundle is ad hoc signed. Neither is for store distribution. No certificate, keystore or private profile is included. Assign your own production signing identities before distribution. The Android Gradle release target currently signs with the local debug key.


## Features and boundaries

- Single or multiline links, plain and Base64 feeds, legacy VMess QR JSON, client outbounds in Xray JSON, QR from the system image picker, clipboard, private sharing, favorites and groups. No live camera scan. JSON is imported as individual outbounds. Custom listeners, root env, DNS rules and routing are discarded. Private-file references, certificate overrides, chained and unsupported transports may be rejected. Clash YAML, SSH, TUIC, proprietary encrypted files and nonzero legacy VMess alterId are outside this build.
- The pinned parser handles VLESS, VMess AEAD, Shadowsocks, Trojan, Hysteria2 and SOCKS links. HTTP and WireGuard are available as client JSON. Always verify provider compatibility. Only import trusted profiles. Vayu does not promise that arbitrary Xray configurations will work.
- Use the Subscriptions tab for an optional Authorization header. HTTPS only, same-origin redirects, 2 MiB maximum body and up to 1,500 candidates. An empty or invalid update preserves the previous feed. Valid rows in a partial update replace the old group. Usage and expiry require the provider's Subscription-Userinfo header. Manual group changes require disconnecting. Automatic checks never restart a connection.
- Android and Apple storage use AES-GCM with Android Keystore or Keychain. Do not lose the local key. Copying a profile places secrets on the system clipboard. Metrics are sampled locally via an ephemeral loopback port. Other local processes may reach the local proxy and metrics. No analytics, cloud sync or browsing history. The encrypted store includes recent probe timings, result status, selection scope and node identifiers. The upstream server, subscription provider and DNS service can see connection data.
- The client's UI is Flutter with Material UI, Lucide, Manrope and Vazirmatn. The landscape was made using the built-in imagegen tool. The generation text is in assets/illustration-prompt.txt.

## Direct access to Iran

While disconnected, open Settings → Routing and turn on **Direct access to Iran**. The switch is off by default and persisted in local preferences. A direct destination sees the user's public IP. In Proxy mode only applications configured to use Vayu enter these rules.

The selected server remains the default outbound. Xray checks only the main inbound against `geosite:ir` and `geoip:ir`. HTTP, TLS and QUIC hostname detection is used only for routing. The original destination is kept. AsIs avoids resolving every unlisted hostname locally. Only visible domains and known destination IPs can match. Shared networks, hidden names and registration changes can produce incomplete or inaccurate results. Health checks remain on the selected server. On macOS, the TUN DNS rules take precedence and the direct outbound binds to the physical interface.

The [bundled snapshots](licenses/SOURCES.md#iranian-routing-data) include 1,751 IPv4 and 578 IPv6 allocations plus 190 domain suffixes including .ir and .ایران. They work offline and are independent of subscriptions. To regenerate from verified upstream inputs, run `python3 tool/geo.py`. Review list changes and update the pinned digests when refreshing.

## Subscription refresh

The default is five minutes while using Vayu. Choose 5, 15, 60, 360 or 1,440 minutes in Settings, or choose Manual to disable scheduling and automatic preparation. Upgrades preserve hourly, six-hour and daily choices. The old zero value becomes the new five-minute default. Set Manual again to opt out. Only remote HTTPS subscriptions are fetched.

On Android a single persisted [JobScheduler job](https://developer.android.com/reference/android/app/job/JobInfo.Builder#setPeriodic(long)) runs when the system has a network and battery is not low. Its minimum period is 15 minutes. Power management, force-stop and manufacturer policies can delay jobs. Reopening Vayu checks for missed updates. A scheduled check reuses the active app if available. Otherwise a temporary Flutter engine runs the same code without opening a screen. No background VPN or permanent service is started for this task. Other platforms check while in use and on resume.

Checks use ETag and Last-Modified when available, and skip reparsing identical bodies. Failed downloads back off, keep the old list and show their status in Subscriptions. An update that would remove the active server waits for a later check. Subscription credentials stay in the local encrypted store.

After you agree to background tests, Prepare servers uses a small sample of up to three candidate routes from subscriptions, only while disconnected. If two healthy candidates are fresh, it skips the probes. User-initiated checks and connects take precedence. Disable this independently in Settings. Tests use data, may count against provider quotas and reveal the device IP to relays.

## Smart selection and route verification

The public feed is added once per installation or upgrade. Existing selections are retained. The placeholder stays available for manual retry after an initial download failure. Removing the subscription is persistent. An automatic refresh never turns on the VPN or proxy. Use only providers you trust. Both the feed host and individual relays may learn your IP. A public server can intercept unencrypted application traffic. A verified status does not establish that the relay is trustworthy.

- Confirming the route test allows small HTTPS requests through candidate servers to cp.cloudflare.com and www.gstatic.com. The app verifies the TLS certificate and expects a 204 status from /generate_204. The number in the UI is the time to the response header, including the proxy connection and TLS. It measures reachability on those paths only. It cannot establish bandwidth, real location, device-wide routing or access to every service.
- Ping all uses the visible list. Test feed uses just that subscription. The server menu can test a single profile. An isolated, temporary Xray instance routes fixed loopback inbounds to the intended outbounds. There are up to six active probes, a four-second limit per probe and twelve profiles per core batch. Tests skip explicitly local and private hosts. Domain names are checked syntactically. DNS changes and malicious upstreams are outside this protection.
- During the sweep fresh successes sort above unknown and failed profiles. Cancel keeps completed results. The early-connect button retests eligible successful profiles without waiting for the sweep. After the first pass, up to six leaders are checked on a second origin. If they all fail that origin, the first-pass results are retained. The completion count describes the first pass. The ready list reflects the latest checks.
- Quality uses six recent trials per profile with separate network-type histories. Observed download throughput and a successful streak weigh 25% each, median latency and success rate weigh 20% each, and relative jitter weighs 10%. Throughput is a passive estimate with a neutral default. Direct Iran sessions skip speed learning. Results are fresh for ten minutes and expire after a day.
- Smart connect skips recognized plaintext profiles. It first tries one recent healthy route if available and verifies it after activation. On failure it tries recent winners plus different hosts and transports in groups of six. The quick deadline is 3.3 seconds per group, with up to 420 ms after the first success for nearby contenders. It starts no new batch after 18 seconds or new connection attempt after 20 seconds. An in-flight check or OS consent prompt can take longer. Canceled requests carry no penalty.
- The active outbound is then checked via fixed loopback inbounds on that same core, trying Google then Cloudflare if necessary. A failed smart activation is stopped before the next, up to three activations in one search. Manual connections are also checked once test consent has been given and stay on the selected server. Check current route repeats the test. Manual checks and route verification expire after ten minutes.
- A successful smart search remembers the chosen subscription or favorites filter for the home button. Searches save matching IDs, not the typed text. Empty selections require a new choice. Use All with an empty search to widen the pool intentionally.

## Smart connect 2 and platform controls

Opt in to automatic failover in Settings. Smart sessions can retain up to two recently tested encrypted backups from distinct hosts in the same selection. Xray checks them and the primary against Cloudflare approximately every 45 seconds. Weighted least-load routing prefers the primary. Iran rules still take precedence. Existing sockets may need retries and the exit IP may change. If every route fails, unrelated traffic has no direct fallback. This feature is not a system kill switch.

macOS adds a status menu, login setting and optional recovery after wake. Closing the window keeps the app running. Android adds a tile, widget, approximate notification rates and optional recovery on network changes when the UI is active. The recovery setting can restart the tunnel, temporarily interrupting protection. Use Shift+Command+V on macOS, Ctrl+Shift+V on Windows and Linux, or the iOS home screen quick action.

## Signed releases

Use [stable downloads](https://github.com/mrdrliam/vayu/releases/latest). GitHub Actions artifacts can have temporary Android signers. Back up profiles before replacing an incompatible installation. macOS builds are ad hoc signed. iOS requires local provisioning.

The app checks GitHub on launch and every 12 hours while visible, except on iOS. Checks can be disabled. Downloads are opt-in. The stable channel rejects betas. The beta channel also considers public prereleases. The client authenticates Ed25519 metadata with a pinned public key, restricts HTTPS redirects, checks version and build, and validates package length and SHA-256. Android verifies the installed signer and opens the package installer. macOS stages and checks the signed bundle before swapping it in a writable location after confirmation. Windows and Linux reveal the verified portable archive for manual extraction.

To package a release, stage the five archives named in tool/release.py. Keep both private keys outside the repository and release folder. Run with an Ed25519-capable OpenSSL and an isolated key file with mode 0600.

~~~sh
python3 tool/release.py "$DIST" --key "$SIGNING_KEY_PATH" --notes "$NOTES"
VAYU_RELEASE_DIR="$DIST" flutter test test/releases_test.dart
~~~

Publish the matching v-prefixed tag with vayu-update.json and those assets. GitHub Actions does not receive the update signing key.

## Build

Use Flutter 3.50.4, Dart 3.14, Python 3.9+ and the Flutter build dependencies of the target OS. Run commands from the repository root. The native preparation script checks SHA-256 for every downloaded archive, including cached files. Set `VAYU_CACHE` to reuse downloads. The default is `build/downloads`. Re-run the script after deleting native libraries.

```sh
flutter pub get --enforce-lockfile
python3 tool/native.py android
flutter build apk --release --target-platform android-arm64
```

| Target | Native setup | Build | Output |
| --- | --- | --- | --- |
| Android | `python3 tool/native.py android` | `flutter build apk --release --target-platform android-arm64` | `build/app/outputs/flutter-apk/app-release.apk` |
| macOS | `python3 tool/native.py macos` | `bash mac/build.sh` | `build/release/Vayu.app` |
| iOS | `python3 tool/native.py ios` | `flutter build ios --release --no-codesign` | `build/ios/iphoneos/Runner.app` |
| Windows | `python tool/native.py windows` | `flutter build windows --release` | `build/windows/x64/runner/Release` |
| Linux | `python3 tool/native.py linux` | `flutter build linux --release` | `build/linux/x64/release/bundle` |

For prebuilt desktop bundles, open [Desktop builds](https://github.com/mrdrliam/vayu/actions/workflows/desktop.yml), select a successful run and download the Windows or Linux artifact while signed in to GitHub. Extract the artifact and the archive inside it. Keep the entire Windows or Linux bundle together. On Ubuntu install clang, cmake, ninja-build, pkg-config, libgtk-3-dev and libsecret-1-dev. Windows requires Visual Studio with Desktop development with C++. Android uses SDK 36, NDK 28.2.13676358 and Java 17 or later. Apple builds require Xcode. For iOS deployment open `ios/Runner.xcworkspace` to configure signing. Mac builds use the Swift host under `mac/` and a custom script.

## Android builds on GitHub Actions

Push to main or select Run workflow in [Android APK](https://github.com/mrdrliam/vayu/actions/workflows/android.yml). Each successful run publishes two ARM64 artifacts with individual SHA-256 files. Unzip one artifact and install its APK.

- **Vayu-Android-arm64** loads native libraries directly from the APK and saves installed storage.
- **Vayu-Android-arm64-compact** compresses those same libraries for download. Android extracts them when installed. Build it locally with `ORG_GRADLE_PROJECT_compactApk=true flutter build apk --release --target-platform android-arm64`.

The two artifacts in a run share a signing key. Without a configured signing key the CI machine generates a temporary test key. Android updates require the same signer as the installed app. Keep an existing install if you have no backup. To use a persistent distribution key, configure repository Actions secrets `VAYU_KEYSTORE_BASE64`, `VAYU_STORE_PASSWORD`, `VAYU_KEY_ALIAS` and `VAYU_KEY_PASSWORD`. Local distribution builds use `VAYU_KEYSTORE` pointing to an absolute file path plus the same three password and alias environment variables. Keep signing material outside the repository.

## Code map

- `lib/ui/` holds the bilingual screens and controls. `lib/platform/` handles host differences.
- `lib/engine.dart`, `lib/health.dart` and `lib/store.dart` handle Xray, route scoring and application state respectively.
- `apple/` shares Swift bindings and encrypted storage. Each OS owns its native lifecycle.
- `desktop/` contains the Windows and Linux worker and common packaging rules.
- `lib/maintenance.dart` handles background refresh, preparation and timing. Android launches scheduled work through `RefreshJob.kt`.
- `test/` and `tool/` contain Dart tests and local native fixtures.

## Reproducing verification

On Apple Silicon run `python3 tool/native.py macos` followed by `bash tool/verify.sh` to compile the native test probe, generate a temporary local TLS fixture, run the analyzer and the Flutter tests and render phone and desktop checks under build/qa. This also runs local macOS descriptor transfer, route construction, relay preparation, conflict detection and socket-pair IPv4 and IPv6 TUN packet tests. These need no administrator access. The certificate is scoped to the test process and the test key is removed at exit. A plain `flutter test` uses mocks without the native probe and skips the local TLS fixture.

For the desktop smoke test run `python3 tool/fixture.py` after verification in a separate terminal. In this directory run `bash mac/build.sh --loopback` then `build/LoopCheck.app/Contents/MacOS/Vayu`. Close other local proxies on 10808 first. The fixture accepts only a test request to the documentation address 192.0.2.1 port 19892 and routes it to a fixed local HTTP response. Stop the fixture with Ctrl+C. These tests use no provider accounts.

## Verification history

0.6.0 passed 39 Flutter tests. Local Xray fixtures verified the direct and proxy paths, suffix boundaries, visible HTTP host detection and health-check isolation. The macOS TUN packet tests verified the two IPv4 and IPv6 paths with real .dat files, separate loopback receivers and the existing DNS rules. No live route was changed.

macOS 0.5.2 verified A and AAAA traffic using the Swift-generated routing configuration and synthetic TUN packets. An additional in-memory TUN check used the local SOCKS relay and the two built-in connectivity sites. DNS over HTTPS, certificate validation and both HTTP 204 responses succeeded without changing host routes.

macOS 0.5.1 passed the read-only TUN preflight on an IPv4-only network where 0.5.0 failed before administrator approval. Regression tests cover either missing IP family, a missing uplink, malformed route output and conflicting tunnels. After setup Vayu still requires both IP families to route through its new interface. The tests did not modify system routes.

Android 0.4.1 extends the Home artwork behind the status bar. The app keeps controls clear of the camera cutout and navigation buttons. Both three-button and gesture navigation were checked on an Android 10 emulator.

Some live checks below refer to the earlier Android and macOS builds. They do not establish results on the new hosts.

- 38 Flutter tests passed with the native probe, local HTTPS feed fixture and four layout sizes across five platform configurations. Coverage includes feed migration and removal, scope retention, cancellation, ranking, simulated failed activations and retries, QR round trip, mixed imports and rejected updates.
- Android API 29 ARM64 emulator with a 9,500-byte fixed payload verified on HTTP proxy, SOCKS5, TUN and Proxy again. Verified port closure, persisted selection, install and upgrade, stored profile recovery, VPN denial and retry, repeated connection, live transfer through the VLESS TUN, app exclusion selection and disconnect.
- macOS ARM64 app launch and visual check on 0.2.0 and rendered UI tests on 0.3.0. The isolated native Flutter integration test transferred a known 9,500-byte response through both SOCKS5 and HTTP on the local listener and a local VLESS server. It checked counters and shutdown. A separate local libXray-to-libXray test verified VMess traffic.
- Protocol compatibility checks for REALITY with Vision, XHTTP, gRPC, WireGuard and HTTP outbounds cover core configuration acceptance. Public server tests used the available feed, with no exhaustive protocol matrix. Privileged creation and removal of a real Mac utun and live system routes, system-wide macOS proxy changes, a physical phone, store review, independent security audit and extensive network transitions remain untested.

- During the 0.2.0 tests a separate Xray HTTPS check found 86 first-pass successes in an earlier snapshot of 237 public profiles in 160.4 seconds. All six leaders also passed the second origin. Later the feed returned 307 compatible profiles. Two macOS smart-start trials using the native Flutter bridge reached confirmation in 1.95 and 1.81 seconds excluding the initial feed fetch. In a separate full sweep in the released Android app on the emulator, 222 of the 307 profiles passed. A subsequent smart activation got a verified HTTPS response in 433 ms on the selected route. This is the duration of the final HTTPS test, excluding selection and setup. The displayed profile names and flags come from the provider. They do not prove the exit location. Results vary by network and time. Public feed access is not part of the automated test suite.

## Implementation references

The [Xray Darwin adapter](https://github.com/XTLS/Xray-core/blob/v26.12.22/proxy/tun/tun_darwin.go) accepts an existing descriptor. The [SOCKS inbound](https://github.com/XTLS/Xray-core/blob/v26.12.22/proxy/socks/server.go) also accepts HTTP requests. Mac interface creation uses the [XNU utun control](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/net/if_utun.c). See [Android foreground service types](https://developer.android.com/develop/background-work/services/fgs/service-types) for the special use service declaration.
