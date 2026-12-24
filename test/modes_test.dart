import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:vayu/engine.dart';
import 'package:vayu/platform/host.dart';
import 'package:vayu/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <Json>[];
  Vayu example(bool mobile) =>
      Vayu(host: mobile ? AppHost.android : AppHost.macOS)
        ..data['system'] = true
        ..data['excluded'] = ['dev.test.app']
        ..data['groups'] = [
          {
            'id': 'test',
            'nodes': <Json>[
              {
                'protocol': 'trojan',
                'settings': {'address': 'test.example', 'port': 443},
                'streamSettings': {'security': 'tls'},
              },
            ],
          },
        ];
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(platform, (method) async {
      if (method.method == 'invoke')
        return '{"success":true,"data":{"ports":[24101,24102,24103]}}';
      if (method.method == 'start') calls.add(jsonDecode(method.arguments));
      return '{"success":true}';
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(platform, null));
  for (final mobile in [true, false]) {
    test(
      mobile
          ? 'Android VPN and app proxy are exclusive'
          : 'Mac TUN never enables the saved system proxy',
      () async {
        final state = example(mobile);
        expect(state.tun, mobile);
        for (final mode in ['proxy', 'tun', 'proxy']) {
          await state.setMode(mode);
          await state.connect();
          final request = calls.last;
          final listeners = request['config']['inbounds'] as List;
          expect(request['mode'], mode);
          expect(request['session']['mode'], mode);
          expect(request['system'], !mobile && mode == 'proxy');
          expect(
            request['excluded'],
            mobile && mode == 'tun' ? ['dev.test.app'] : [],
          );
          expect(listeners.length, 3);
          if (mode == 'proxy') {
            expect(listeners.first['protocol'], 'socks');
            expect(listeners.first['port'], 10808);
            expect(listeners.every((n) => n['listen'] == '127.0.0.1'), true);
          } else {
            expect(listeners.first['protocol'], 'tun');
            expect(listeners.any((n) => n['port'] == 10808), false);
          }
          await state.setMode(mode == 'proxy' ? 'tun' : 'proxy');
          expect(state.mode, mode);
          await state.stop();
          expect(state.mode, mode);
        }
        expect(calls.length, 3);
      },
    );
  }
  test(
    'Mode switch is blocked during discovery, recovery and vault lock',
    () async {
      final state = example(true)..busy = 'smart';
      await state.setMode('proxy');
      expect(state.tun, true);
      state.busy = null;
      state.stale = true;
      await state.setMode('proxy');
      expect(state.tun, true);
      state.stale = false;
      state.locked = true;
      await state.setMode('proxy');
      expect(state.tun, true);
      state.locked = false;
      await state.setMode('unknown');
      expect(state.tun, true);
    },
  );
}
