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
      server.listen((req) async {
        seen.add(req.headers.value('Authorization') ?? '');
        if (mode == 0) {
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
            mode = 1;
            await s.importText(url, replace: s.groups.single);
            expect(title(s.current!), 'Second');
            expect(s.groups.single['name'], 'Test group');
            for (mode = 2; mode <= 4; mode++) {
              await expectLater(
                s.importText(url, replace: s.groups.single),
                throwsA(isA<Problem>()),
              );
              expect(title(s.current!), 'Second');
            }
            expect(seen, List.filled(5, 'Bearer fixture'));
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
