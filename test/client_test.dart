import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:vayu/engine.dart';
import 'package:vayu/main.dart';
import 'package:vayu/platform/host.dart';
import 'package:vayu/store.dart';

const id = '11111111-1111-4111-8111-111111111111';
const addr = '127.0.0.1';
const vless = 'vless://$id@$addr:19890?security=none&type=tcp#Local';
final vmess =
    'vmess://' +
    base64Encode(
      utf8.encode(
        jsonEncode({
          'id': id,
          'ps': 'سرویس آزمایشی',
          'add': 'example.org',
          'port': '443',
          'net': 'ws',
          'tls': 'tls',
          'host': 'example.org',
          'path': '/demo',
        }),
      ),
    );
Json example(int i) => {
  'protocol': ['vless', 'vmess', 'trojan', 'shadowsocks', 'hysteria'][i % 5],
  'settings': {'address': 'test$i.example', 'port': 443, 'id': id},
  'tag': [
    'Amsterdam  •  01',
    'Frankfurt  •  02',
    'Stockholm  •  03',
    'Paris  •  04',
    'London  •  05',
    'برلین - نام بسیار طولانی برای آزمون نمایش متن در صفحه کوچک بدون سرریز',
  ][i % 6],
  'streamSettings': {
    'network': ['raw', 'ws', 'grpc', 'tcp', 'hysteria'][i % 5],
    'security': ['reality', 'tls', 'tls', 'none', 'tls'][i % 5],
  },
};

Future<void> capture(WidgetTester t, String name) async {
  if (Platform.environment['VAYU_SHOTS'] == null) return;
  final surface = t.firstRenderObject<RenderRepaintBoundary>(
    find.byKey(const Key('screen')),
  );
  await t.runAsync(() async {
    final image = await surface.toImage(pixelRatio: 1);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(
      Platform.environment['VAYU_SHOTS']! + '/$name.png',
    ).writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Iran routing is optional, scoped to the primary inbound and relay-first',
    () async {
      final state = Vayu(host: AppHost.macOS);
      expect(state.directIran, isFalse);
      final node = example(0);
      for (final tun in [true, false]) {
        final normal = runtimeConfig(node, 51209, tun);
        expect(normal.containsKey('routing'), isFalse);
        expect(normal['outbounds'], hasLength(1));
        expect(normal['inbounds'][0].containsKey('sniffing'), isFalse);
        final cfg = runtimeConfig(node, 51209, tun, directIran: true);
        expect(cfg['outbounds'][0]['tag'], 'proxy');
        expect(cfg['outbounds'][1], {
          'tag': 'direct-ir',
          'protocol': 'freedom',
        });
        expect(cfg['inbounds'][0]['sniffing']['routeOnly'], isTrue);
        final rules = cfg['routing']['rules'] as List;
        expect(rules, hasLength(2));
        for (final rule in rules) {
          expect(rule['inboundTag'], ['in']);
          expect(rule['outboundTag'], 'direct-ir');
        }
        expect(rules.first['domain'], ['geosite:ir']);
        expect(rules.last['ip'], ['geoip:ir']);
        final dir = Platform.environment['VAYU_SHOTS'];
        if (dir != null) {
          await File(
            '$dir/geo-${tun ? "tun" : "proxy"}.json',
          ).writeAsString(jsonEncode(cfg));
        }
      }
      state.session = {'mode': 'proxy'};
      await state.option({'directIran': true});
      expect(state.directIran, isFalse);
      state.dispose();
    },
  );
  test('Legacy VMess migration and parser boundaries', () async {
    final o = legacyVMess(vmess);
    expect(o['settings']['id'], id);
    expect(o['streamSettings']['wsSettings']['host'], 'example.org');
    expect(o['streamSettings']['tlsSettings']['serverName'], 'example.org');
    expect(() => legacyVMess('vmess://invalid'), throwsA(anything));
    expect(() => parseNodes('invalid!'), throwsA(isA<Problem>()));
    expect(
      () => fetchSubscription('http://127.0.0.1', 'test'),
      throwsA(isA<Problem>()),
    );
    expect(
      runtimeConfig(example(0), 51412, false)['inbounds'][0]['listen'],
      '127.0.0.1',
    );
    expect(
      runtimeConfig(example(0), 51412, true)['inbounds'][0]['protocol'],
      'tun',
    );
  });
  test(
    'Real libXray conversion, de-duplication, partial import, safe update',
    () async {
      final bin = Platform.environment['VAYU_PROBE'];
      final dispatcher =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      dispatcher.setMockMethodCallHandler(platform, (call) async {
        if (call.method == 'save') return '';
        if (bin != null) {
          final p = await Process.start(bin, []);
          p.stdin.writeln(call.arguments);
          await p.stdin.close();
          final response = await utf8.decoder
              .bind(p.stdout)
              .transform(const LineSplitter())
              .firstWhere((s) => s.startsWith('{'));
          await p.exitCode;
          return response;
        }
        return jsonEncode({
          'success': true,
          'data': {
            'outbounds': [example(0)],
          },
        });
      });
      final state = Vayu();
      final text = [
        vless,
        vless,
        vmess,
        'trojan://abc@example.com:443?security=tls#France',
        'ss://YWVzLTI1Ni1nY206cGFzc3dvcmQ=@example.com:8388#Tokyo',
        'hysteria2://secret@example.com:443#HY',
        'invalid://not-a-supported-node',
      ].join('\n');
      await state.importText(base64Encode(utf8.encode(text)));
      expect(state.nodes.length, bin == null ? 2 : 5);
      expect(state.alert, contains('ناسازگار'));
      final prev = state.data;
      await expectLater(
        state.importText('invalid!', replace: state.groups.single),
        throwsA(isA<Problem>()),
      );
      expect(state.data, prev);
      await state.star(state.current!);
      expect(state.favorite(state.current!), true);
      await state.remove(group: state.groups.first);
      expect(state.nodes, isEmpty);
      dispatcher.setMockMethodCallHandler(platform, null);
    },
  );
  test('No change to the live profile cache when saving fails', () async {
    final state = Vayu();
    await expectLater(
      state.commit({'selected': 'other'}),
      throwsA(isA<Problem>()),
    );
    expect(state.data.containsKey('selected'), false);
  });
  test('QR image import round trip', () async {
    final recording = ui.PictureRecorder();
    final canvas = ui.Canvas(recording);
    canvas.drawColor(const Color(0xffffffff), ui.BlendMode.src);
    canvas.translate(64, 64);
    QrPainter(
      data: vless,
      version: QrVersions.auto,
      gapless: true,
    ).paint(canvas, const Size.square(512));
    final png = await recording.endRecording().toImage(640, 640);
    final bytes = await png.toByteData(format: ui.ImageByteFormat.png);
    png.dispose();
    final d = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    d.setMockMethodCallHandler(
      platform,
      (c) async => bytes!.buffer.asUint8List(),
    );
    try {
      expect(await pickQR(), vless);
    } finally {
      d.setMockMethodCallHandler(platform, null);
    }
  });
  setUpAll(() async {
    for (final font in {
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
      'Manrope': 'assets/Manrope.ttf',
      'Vazir': 'assets/Vazir.ttf',
      'Lucide': 'assets/Lucide.ttf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
  });
  testWidgets('Android schedules once and cancels work in manual mode', (
    tester,
  ) async {
    final dispatcher =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final scheduled = <int>[];
    final saved = {
      'seedV2': true,
      'auto': 1,
      'favorites': [],
      'groups': [
        {
          'id': 'feed',
          'url': 'https://updates.example/sub',
          'nodes': [],
          'updated': now,
        },
      ],
      'agent': 'Vayu/0.4',
    };
    dispatcher.setMockMethodCallHandler(platform, (call) async {
      if (call.method == 'load') return jsonEncode(saved);
      if (call.method == 'scheduleRefresh')
        scheduled.add(call.arguments as int);
      return null;
    });
    final state = Vayu(host: AppHost.android);
    try {
      await state.init();
      await tester.pump();
      expect(state.locked, isFalse);
      expect(scheduled, [60]);
      await state.option({'minutes': 5});
      await tester.pump();
      await state.option({'language': 'en'});
      await state.option({'minutes': 0});
      await tester.pump();
      expect(scheduled, [60, 5, 0]);
      await state.option({'minutes': 15});
      await tester.pump();
      await state.remove(group: state.groups.single);
      await tester.pump();
      expect(scheduled, [60, 5, 0, 15, 0]);
    } finally {
      state.dispose();
      dispatcher.setMockMethodCallHandler(platform, null);
    }
  });

  for (final (top, bottom) in [(24.0, 48.0), (48.0, 24.0)]) {
    testWidgets(
      'Android home draws behind the bars, controls avoid $top/$bottom',
      (tester) async {
        const size = Size(384, 854);
        final padding = FakeViewPadding(top: top, bottom: bottom);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size
          ..viewPadding = padding
          ..padding = padding;
        addTearDown(tester.view.reset);
        final state = Vayu(host: AppHost.android)..loaded = true;
        await tester.pumpWidget(Client(state));
        await tester.pumpAndSettle();
        final sky = find.byWidgetPredicate((w) {
          if (w is! Image) return false;
          final p = w.image;
          final source = p is ResizeImage ? p.imageProvider : p;
          return source is AssetImage && source.assetName == 'assets/dawn.png';
        });
        expect(tester.getTopLeft(sky).dy, 0);
        final logoY = tester.getTopLeft(find.text('EN')).dy;
        expect(logoY, greaterThanOrEqualTo(top));
        expect(
          tester.getBottomLeft(find.text('خانه')).dy,
          lessThan(size.height - bottom),
        );
        final bars = SystemChrome.latestStyle!;
        expect(bars.statusBarColor, Colors.transparent);
        expect(bars.statusBarIconBrightness, Brightness.light);
        expect(bars.systemNavigationBarColor, Colors.transparent);
        expect(bars.systemNavigationBarIconBrightness, Brightness.light);
        expect(bars.systemNavigationBarContrastEnforced, isFalse);

        state.busy = 'smart';
        state.update();
        await tester.pump();
        expect(tester.getTopLeft(find.byType(LinearProgressIndicator)).dy, top);
        expect(tester.getTopLeft(find.text('EN')).dy, logoY);
        expect(tester.getTopLeft(sky).dy, 0);
        state.busy = null;
        state.update();
        await tester.pumpAndSettle();
        await tester.tap(find.text('تنظیمات'));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(find.text('EN')).dy, logoY);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (host, size) in [
    for (final host in [AppHost.android, AppHost.ios]) ...[
      (host, const Size(390, 844)),
      (host, const Size(320, 568)),
    ],
    (AppHost.macOS, const Size(1152, 760)),
    (AppHost.macOS, const Size(900, 600)),
    (AppHost.windows, const Size(1152, 760)),
    (AppHost.linux, const Size(900, 600)),
  ]) {
    testWidgets(
      '${host.name} bilingual console, input validation, keyboard and long lists at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        final mobile = host.mobile;
        final state = Vayu(host: host)..loaded = true;
        final dispatcher =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        dispatcher.setMockMethodCallHandler(platform, (c) async => '');
        await tester.pumpWidget(
          RepaintBoundary(key: const Key('screen'), child: Client(state)),
        );
        await tester.runAsync(() async {
          await precacheImage(
            const AssetImage('assets/dawn.png'),
            tester.element(find.byType(Shell)),
          );
        });
        await tester.pumpAndSettle();
        final name = '-${host.name}-${size.width.toInt()}';
        await capture(tester, 'empty$name');
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus, isNotNull);
        await tester.tap(find.byType(Power));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'not a config');
        await tester.tap(find.text('ذخیره'));
        await tester.pumpAndSettle();
        expect(find.textContaining('کانفیگ سازگار'), findsOneWidget);
        await tester.tap(find.byTooltip('بستن').first);
        await tester.pumpAndSettle();
        final nodes = List.generate(12, example);
        state.data['groups'] = [
          {
            'id': 'one',
            'name': 'My test subscription',
            'url': 'https://example.org',
            'updated': now,
            'info': 'total=234234234;download=12123',
            'nodes': nodes,
          },
        ];
        state.data['selected'] = nodeId(nodes.first);
        state.data['favorites'] = [nodeId(nodes.first)];
        state.update();
        await tester.pumpAndSettle();
        await capture(tester, 'main$name');
        for (final (i, ms) in [834, 792, 956, 1119, 883, -1].indexed) {
          state.ranking.record(nodes[i], ms);
        }
        state.ranking.record(nodes[0], 841);
        state.data['automatic'] = true;
        state.update();
        await tester.pumpAndSettle();
        await capture(tester, 'smart$name');
        expect(state.tun, mobile);
        await tester.tap(
          find.byKey(ValueKey(mobile ? 'mode-proxy' : 'mode-tun')).first,
        );
        await tester.pumpAndSettle();
        if (!mobile) {
          expect(state.tun, false);
          await tester.tap(find.text('انصراف'));
          await tester.pumpAndSettle();
          expect(state.tun, false);
          await tester.tap(find.byKey(const ValueKey('mode-tun')).first);
          await tester.pumpAndSettle();
          await tester.tap(find.text('انتخاب TUN'));
          await tester.pumpAndSettle();
        }
        expect(state.tun, !mobile);
        await capture(tester, 'changed$name');
        if (host == AppHost.macOS) {
          await tester.tap(find.text('تنظیمات').first);
          await tester.pumpAndSettle();
          expect(find.text('DNS تونل'), findsOneWidget);
          expect(state.macDns, 'auto');
          await capture(tester, 'tun-dns$name');
          await tester.tap(find.text('خودکار').first);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Google').last);
          await tester.pumpAndSettle();
          expect(state.macDns, '8.8.8.8');
          await tester.tap(find.text('سرورها').first);
          await tester.pumpAndSettle();
        }
        await tester.tap(
          find.byKey(ValueKey(mobile ? 'mode-tun' : 'mode-proxy')).first,
        );
        await tester.pumpAndSettle();
        expect(state.tun, mobile);
        await tester.tap(find.text('سرورها').first);
        await tester.pumpAndSettle();
        await capture(tester, 'ranked$name');
        state.data['automatic'] = false;
        state.update();
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'طولانی');
        await tester.pumpAndSettle();
        expect(find.textContaining('برلین'), findsNWidgets(2));
        await tester.tap(find.text('اشتراک‌ها').first);
        await tester.pumpAndSettle();
        expect(find.text('My test subscription'), findsOneWidget);
        await tester.tap(find.text('تنظیمات').first);
        await tester.pumpAndSettle();
        await capture(tester, 'options$name');
        final direct = find.byKey(const ValueKey('direct-iran'));
        await tester.ensureVisible(find.text('مسیریابی'));
        await tester.pumpAndSettle();
        await tester.tap(direct);
        await tester.pumpAndSettle();
        expect(state.directIran, isTrue);
        await capture(tester, 'routing$name');
        await tester.tap(find.text('EN'));
        await tester.pumpAndSettle();
        expect(find.text('Settings'), findsWidgets);
        expect(find.text('Direct access to Iran'), findsOneWidget);
        final updates = find.text('Vayu updates');
        await tester.scrollUntilVisible(
          updates,
          220,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await capture(tester, 'updates$name');
        await tester.tap(find.text('Servers').first);
        await tester.pumpAndSettle();
        await capture(tester, 'english$name');
        expect(tester.takeException(), null);
        dispatcher.setMockMethodCallHandler(platform, null);
      },
    );
  }
}
