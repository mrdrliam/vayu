import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:vayu/engine.dart';
import 'package:vayu/platform/host.dart';
import 'package:vayu/store.dart';

// QA entry point. Uses only synthetic profiles and the local fixtures.
// Does not load or persist any preferences or change the system proxy.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = Vayu(host: AppHost.macOS);
  try {
    final parsed = await parseNodes(
      'vless://11111111-1111-4111-8111-111111111111@127.0.0.1:19890?security=none&type=tcp#Local',
    );
    store.data['groups'] = [
      {'nodes': parsed.nodes},
    ];
    await store.connect();
    final result = await Process.run('/usr/bin/curl', [
      '--noproxy',
      '',
      '--max-time',
      '5',
      '--socks5-hostname',
      '127.0.0.1:10808',
      '-fsS',
      'http://192.0.2.1:19892/',
    ]);
    if (result.exitCode != 0 || result.stdout != 'VAYU_LOCAL_VERIFIED' * 500)
      throw StateError('SOCKS response mismatch');
    final http = await Process.run('/usr/bin/curl', [
      '--noproxy',
      '',
      '--max-time',
      '5',
      '-x',
      'http://127.0.0.1:10808',
      '-fsS',
      'http://192.0.2.1:19892/',
    ]);
    if (http.exitCode != 0 || http.stdout != 'VAYU_LOCAL_VERIFIED' * 500) {
      throw StateError('HTTP proxy response mismatch');
    }
    await store.tick();
    if ((store.rx ?? 0) < 9500) throw StateError('Counter error');
    await store.stop();
    final status = await invoke('getXrayState');
    if (status['running'] != false) throw StateError('stop failed');
    print(
      'PASS native macOS bridge, Xray, VLESS, SOCKS5 + HTTP proxy 9500 bytes each, counters and shutdown',
    );
    exit(0);
  } catch (e) {
    print('FAIL: $e');
    exit(1);
  }
}
