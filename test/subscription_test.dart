import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vayu/engine.dart';
import 'package:vayu/store.dart';

class _LocalTrust extends HttpOverrides {
  final SecurityContext testContext;
  final List<int> fixture;
  final int port;
  _LocalTrust(this.testContext, this.fixture, this.port);
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(testContext)
        ..badCertificateCallback = (cert, h, p) =>
            h == '127.0.0.1' && p == port && listEquals(cert.der, fixture);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final directory = Platform.environment['VAYU_TLS_TEST'];
  test(
    'Loopback HTTPS subscription, refresh, credentials and atomic failures',
    () async {
      final context = SecurityContext()
        ..useCertificateChain('$directory/tls-test.crt')
        ..usePrivateKey('$directory/tls-test.key');
      final client = SecurityContext()
        ..setTrustedCertificates('$directory/tls-test.crt');
      final server = await HttpServer.bindSecure('127.0.0.1', 0, context);
      final url = 'https://127.0.0.1:${server.port}';
      var mode = 0;
      final seen = <String>[];
      final validators = <String?>[];
      var conversions = 0;
      server.listen((req) async {
        seen.add(req.headers.value('Authorization') ?? '');
        validators.add(req.headers.value('if-none-match'));
        if (mode == 5) {
          req.response.statusCode = 304;
        } else if (mode == 0) {
          req.response.headers.add('etag', '"fixture-v1"');
          req.response.headers.add(
            'Subscription-Userinfo',
            'upload=84; download=21; total=1000',
          );
          req.response.write(
            base64Encode(utf8.encode('trojan://test@example.org:443#First')),
          );
        } else if (mode == 1) {
          req.response.write('trojan://test@example.org:443#Second');
        } else if (mode == 2) {
          req.response.write('empty list??');
        } else if (mode == 3) {
          req.response.statusCode = 503;
        } else {
          req.response.statusCode = 302;
          req.response.headers.add('Location', 'https://other.invalid/private');
        }
        await req.response.close();
      });
      final dispatcher =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      dispatcher.setMockMethodCallHandler(platform, (call) async {
        if (call.method == 'save') return '';
        conversions++;
        final q = jsonDecode(call.arguments)['payload']['text'] as String;
        return jsonEncode({
          'success': true,
          'data': {
            'outbounds': [
              {
                'tag': q.split('#').last,
                'protocol': 'trojan',
                'settings': {
                  'address': 'example.org',
                  'port': 443,
                  'password': 'test',
                },
              },
            ],
          },
        });
      });
      final s = Vayu();
      try {
        await HttpOverrides.runWithHttpOverrides(
          () async {
            await s.importText(
              url,
              name: 'Test group',
              authorization: 'Bearer fixture',
            );
            expect(s.groups.single['info'], contains('total=1000'));
            expect(title(s.current!), 'First');
            s.alert = null;
            mode = 5;
            await s.checkAuto();
            expect(seen.length, 1, reason: 'Too early for automatic refresh');
            s.groups.single['updated'] = 0;
            await Future.wait([s.checkAuto(), s.checkAuto(background: true)]);
            expect(seen.length, 2);
            expect(validators.last, '"fixture-v1"');
            expect(s.groups.single['checked'], greaterThan(0));
            expect(s.groups.single['info'], contains('total=1000'));
            expect(conversions, 1);
            mode = 0;
            s.groups.single['checked'] = 0;
            await s.checkAuto(background: true);
            expect(
              conversions,
              1,
              reason: 'Identical 200 body was already parsed',
            );
            mode = 1;
            s.groups.single['checked'] = 0;
            await s.checkAuto();
            expect(conversions, 2);
            expect(s.alert, isNull);
            expect(s.working, false);
            expect(s.active, false);
            mode = 2;
            s.groups.single['checked'] = 0;
            await s.checkAuto();
            expect(s.groups.single['failures'], 1);
            expect(s.groups.single['retryAt'], greaterThan(now));
            final before = seen.length;
            await s.checkAuto();
            expect(
              seen.length,
              before,
              reason: 'Back off after malformed responses',
            );
            expect(s.alert, isNull);
            mode = 1;
            await s.importText(url, replace: s.groups.single);
            expect(s.groups.single.containsKey('retryAt'), isFalse);
            expect(title(s.current!), 'Second');
            expect(s.groups.single['name'], 'Test group');
            for (mode = 2; mode <= 4; mode++) {
              await expectLater(
                s.importText(url, replace: s.groups.single),
                throwsA(isA<Problem>()),
              );
              expect(title(s.current!), 'Second');
            }
            expect(seen.length, 9);
            expect(seen, everyElement('Bearer fixture'));
          },
          _LocalTrust(
            client,
            base64Decode(
              File(
                '$directory/tls-test.crt',
              ).readAsLinesSync().where((s) => !s.startsWith('-')).join(),
            ),
            server.port,
          ),
        );
      } finally {
        dispatcher.setMockMethodCallHandler(platform, null);
        await server.close(force: true);
      }
    },
    skip: directory == null,
  );
}
