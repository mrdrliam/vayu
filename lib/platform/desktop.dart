import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';

// A fresh worker after a TUN session prevents outbound interface controllers
// from affecting later connections. Discovery reuses the lightweight worker.
class CoreWorker {
  CoreWorker._(this.process, this.lines);
  final Process process;
  final StreamIterator<String> lines;
  bool canTunnel = false;
  bool exited = false;

  static Future<CoreWorker> open() async {
    final path = File(
      Platform.resolvedExecutable,
    ).parent.uri.resolve(Platform.isWindows ? 'vayu-core.exe' : 'vayu-core');
    final child = await Process.start(path.toFilePath(), const []);
    child.stdin.encoding = utf8;
    unawaited(child.stderr.drain<void>());
    final lines = child.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .where((line) => line.startsWith('VAYU/'));
    final worker = CoreWorker._(child, StreamIterator(lines));
    unawaited(
      child.exitCode.then<void>((_) {
        worker.exited = true;
      }),
    );
    try {
      worker.canTunnel = (await worker.read()) == 'tun';
      return worker;
    } catch (_) {
      await worker.close();
      rethrow;
    }
  }

  Future<String> read() async {
    if (!await lines.moveNext().timeout(const Duration(seconds: 30))) {
      throw PlatformException(code: 'core');
    }
    return lines.current.substring(5);
  }

  Future<String> call(String arg) async {
    process.stdin.writeln(arg);
    await process.stdin.flush();
    return read();
  }

  Future<void> close() async {
    try {
      await process.stdin.close();
      await process.exitCode.timeout(const Duration(seconds: 8));
    } catch (_) {
      process.kill();
    }
    await lines.cancel();
  }
}

Map<String, dynamic> desktopConfig(
  Map<String, dynamic> cfg, {
  required bool windows,
  required String resolver,
}) {
  final inbound = cfg['inbounds'][0];
  if ((cfg['outbounds'] as List?)?.any((o) => o['tag'] == 'direct-ir') ==
      true) {
    final assets = File(
      Platform.resolvedExecutable,
    ).parent.uri.resolve('data/flutter_assets/assets/geo/');
    cfg['env'] = {'xray.location.asset': assets.toFilePath()};
  }
  if (inbound['protocol'] == 'tun') {
    inbound['settings'] = {
      'name': windows ? 'Vayu' : 'vayu0',
      'mtu': 1500,
      'gateway': ['198.18.77.1/30', 'fd76:6179:7500::1/64'],
      // A Linux default route can have a lower metric than Xray's. Split
      // the prefixes so the OS keeps the existing defaults for the uplink.
      'autoSystemRoutingTable': windows
          ? ['0.0.0.0/0', '::/0']
          : ['0.0.0.0/1', '128.0.0.0/1', '::/1', '8000::/1'],
      'autoOutboundsInterface': 'auto',
      if (windows) 'dns': [resolver],
    };
  }
  return cfg;
}

class DesktopChannel extends MethodChannel {
  DesktopChannel() : super('vayu/native');
  CoreWorker? _worker;
  String? _session;
  Future<void> _tail = Future.value();

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (const {'load', 'save', 'pick'}.contains(method)) {
      return super.invokeMethod<T>(method, arguments);
    }
    final previous = _tail;
    final release = Completer<void>();
    _tail = release.future;
    await previous;
    try {
      return (await _dispatch(method, arguments)) as T?;
    } on PlatformException catch (error) {
      if (error.code == 'core') await _reset();
      rethrow;
    } catch (_) {
      await _reset();
      throw PlatformException(code: 'core');
    } finally {
      release.complete();
    }
  }

  Future<void> _reset() async {
    final old = _worker;
    _session = null;
    _worker = null;
    await old?.close();
  }

  Future<Object?> _dispatch(String method, dynamic args) async {
    if (_worker?.exited == true) await _reset();
    switch (method) {
      case 'session':
        return _session;
      case 'stale':
        return false;
      case 'stop':
        await _reset();
        return '{"success":true}';
      case 'invoke':
      case 'start':
      case 'tunPreflight':
        final worker = _worker ??= await CoreWorker.open();
        if (method == 'invoke') return worker.call(args as String);
        if (method == 'tunPreflight') {
          if (!worker.canTunnel) throw PlatformException(code: 'tunAccess');
          return null;
        }
        final request = jsonDecode(args as String);
        if (request['mode'] == 'tun' && !worker.canTunnel) {
          throw PlatformException(code: 'tunAccess');
        }
        final config = desktopConfig(
          request['config'],
          windows: Platform.isWindows,
          resolver: request['resolver'],
        );
        final result = await worker.call(
          jsonEncode({
            'method': 'runXray',
            'apiVersion': 3,
            'payload': {'xrayJson': jsonEncode(config)},
          }),
        );
        if (jsonDecode(result)['success'] == true) {
          _session = jsonEncode(request['session']);
        } else {
          await _reset();
        }
        return result;
      default:
        throw MissingPluginException(method);
    }
  }
}
