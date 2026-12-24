import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vayu/engine.dart';
import 'package:vayu/main.dart';
import 'package:vayu/store.dart';
import 'package:vayu/platform/host.dart';
import 'package:vayu/releases.dart';

Future<Release> androidPatch() async {
  final ed = Ed25519();
  final pair = await ed.newKeyPair();
  final body = utf8.encode(
    jsonEncode({
      'version': '0.7.1',
      'build': 11,
      'channel': 'stable',
      'notes': 'Android patch',
      'files': {
        'android': {
          'size': 3,
          'sha256': sha256.convert([1, 2, 3]).toString(),
          'name': packages[AppHost.android],
        },
      },
    }),
  );
  final signature = await ed.sign(body, keyPair: pair);
  return Release.parse(
    utf8.encode(
      jsonEncode({
        'payload': base64Encode(body),
        'signature': base64Encode(signature.bytes),
      }),
    ),
    AppHost.android,
    beta: false,
    publicKey: base64Encode((await pair.extractPublicKey()).bytes),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Android upgrade is offered once, then never as a downgrade', () async {
    final patch = await androidPatch();
    expect(patch.newerThan('0.7.0', 10), true);
    expect(patch.newerThan('0.7.1', 11), false);
    expect(patch.newerThan('0.7.0', 11), false);
    expect(patch.newerThan('0.8.0', 10), false);
  });
  test(
    'Only a matching cached Android APK restores the install action',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(platform, (c) async {
        expect(c.method, 'updateDir');
        return dir.path;
      });
      addTearDown(() async {
        messenger.setMockMethodCallHandler(platform, null);
        await dir.delete(recursive: true);
      });
      final patch = await androidPatch();
      final client = ReleaseClient(AppHost.android);
      final apk = File.fromUri(dir.uri.resolve(patch.name));
      expect(await client.cachedApk(patch), isNull);
      await apk.writeAsBytes([1, 2, 3]);
      expect((await client.cachedApk(patch))?.path, apk.path);
      await apk.writeAsBytes([1, 2, 4]);
      expect(await client.cachedApk(patch), isNull);
    },
  );
  testWidgets('Update badge, download progress and install on a narrow phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    final state = Vayu(host: AppHost.android)..loaded = true;
    state.release = await tester.runAsync(androidPatch);
    await tester.pumpWidget(Client(state));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('update-available')), findsOneWidget);
    await tester.tap(find.text('تنظیمات').first);
    await tester.pumpAndSettle();
    expect(find.text('دانلود نسخه'), findsOneWidget);
    state.progress = 42;
    state.update();
    await tester.pump();
    expect(find.text('42%'), findsOneWidget);
    state.progress = null;
    state.package = File('fixture.apk');
    state.update();
    await tester.pumpAndSettle();
    expect(find.text('نصب نسخه'), findsOneWidget);
    state.session = {'mode': 'tun', 'start': now};
    state.update();
    await tester.pump();
    expect(find.text('نصب نسخه'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });
  test('Release URLs require HTTPS on a known distribution host', () {
    for (final url in [
      'http://github.com/x',
      'https://github.com:8080/a',
      'https://github.com.evil.example',
      'https://user@github.com',
      'file:///tmp/x',
    ]) {
      expect(ReleaseClient.trusted(Uri.parse(url)), false);
    }
    expect(
      ReleaseClient.trusted(
        Uri.parse('https://release-assets.githubusercontent.com/a'),
      ),
      true,
    );
  });
  test('Stable outranks prereleases and version sorting is numeric', () {
    expect(compareVersion('0.8.0', '0.8.0-beta.3'), greaterThan(0));
    expect(compareVersion('0.8.0-beta.9', '0.8.0-beta.10'), lessThan(0));
    expect(compareVersion('0.10.0', '0.9.9'), greaterThan(0));
  });
  test(
    'Signed releases reject wrong key, tampering, traversal and beta on stable',
    () async {
      final algorithm = Ed25519();
      final key = await algorithm.newKeyPair();
      final public = base64Encode((await key.extractPublicKey()).bytes);
      final file = {
        'size': 3,
        'sha256': sha256.convert([1, 2, 3]).toString(),
        'name': packages[AppHost.android],
      };
      final data = {
        'channel': 'stable',
        'version': '8.1.0',
        'build': 1000,
        'files': {'android': file},
        'notes': 'Test',
      };
      Future<List<int>> sign({bool tamper = false}) async {
        final blob = utf8.encode(jsonEncode(data));
        final result = await algorithm.sign(blob, keyPair: key);
        return utf8.encode(
          jsonEncode({
            'payload': base64Encode([...blob, if (tamper) 32]),
            'signature': base64Encode(result.bytes),
          }),
        );
      }

      Future<Release> check(List<int> raw, {bool beta = false}) =>
          Release.parse(raw, AppHost.android, beta: beta, publicKey: public);
      final good = await sign();
      final release = await check(good);
      expect(release.newer, true);
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final apk = File.fromUri(dir.uri.resolve('fixture.apk'));
      await apk.writeAsBytes([1, 2, 3]);
      expect(await release.valid(apk), true);
      await apk.writeAsBytes([1, 2, 4]);
      expect(await release.valid(apk), false);
      await expectLater(
        Release.parse(good, AppHost.android, beta: false),
        throwsFormatException,
      );
      await expectLater(check(await sign(tamper: true)), throwsFormatException);
      data['build'] = 1;
      expect((await check(await sign())).newer, false);
      data['version'] = '8.1.0-beta.1';
      data['channel'] = 'beta';
      await expectLater(check(await sign()), throwsFormatException);
      expect((await check(await sign(), beta: true)).version, '8.1.0-beta.1');
      file['name'] = '../bad.apk';
      await expectLater(check(await sign(), beta: true), throwsFormatException);
    },
  );

  final dir = Platform.environment['VAYU_RELEASE_DIR'];
  if (dir != null)
    test(
      'Every staged package matches the pinned public key and release',
      () async {
        final data = await File('$dir/vayu-update.json').readAsBytes();
        for (final host in packages.keys) {
          final release = await Release.parse(data, host, beta: false);
          expect(release.build, appBuild);
          expect(release.version, appVersion);
          expect(await release.valid(File('$dir/' + release.name)), true);
        }
      },
    );
}
