import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:vayu/engine.dart';
import 'package:vayu/health.dart';
import 'package:vayu/platform/host.dart';
import 'package:vayu/store.dart';

Json example(int i) => {
  'protocol': 'vless',
  'tag': '# $i',
  'settings': {'address': 'test$i.example', 'port': 443, 'id': 'id$i'},
  'streamSettings': {'network': 'raw', 'security': 'tls'},
};

class Simulated extends HealthCheck {
  final List<int> attempts;
  final bool wait;
  final List<int> sizes = [];
  Simulated(this.attempts, {this.wait = false});
  final stopSignal = Completer<void>();
  @override
  Future<void> batch(
    List<Json> group, {
    required bool quick,
    required void Function(Json, int) result,
    String host = 'cp.cloudflare.com',
  }) async {
    sizes.add(group.length);
    for (final (i, n) in group.indexed) {
      if (canceled) return;
      result(n, 100 + i * 100);
      if (wait) await stopSignal.future;
    }
  }

  @override
  void cancel() {
    super.cancel();
    if (!stopSignal.isCompleted) stopSignal.complete();
  }

  @override
  Future<int> verify(List<int> ports) async => attempts.removeAt(0);
}

class MemoryStore extends Vayu {
  final Simulated simulated;
  int imports = 0;
  MemoryStore(this.simulated) : super(host: AppHost.macOS);
  @override
  HealthCheck newCheck() => active ? Simulated(simulated.attempts) : simulated;
  @override
  Future<void> commit(Json delta) async {
    data = {...data, ...delta};
  }

  @override
  Future<void> importText(
    String text, {
    String name = '',
    String? authorization,
    Json? replace,
    bool silent = false,
  }) async {
    imports++;
    expect(text, feedUrl);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];
  late List<Json> candidates;
  setUp(() {
    calls.clear();
    candidates = List.generate(32, example);
    messenger.setMockMethodCallHandler(platform, (c) async {
      calls.add(c.method);
      if (c.method == 'invoke')
        return '{"success":true,"data":{"ports":[29180,29181,29182]}}';
      if (c.method == 'start') {
        final m = jsonDecode(c.arguments);
        expect(m['config']['inbounds'].length, 3);
        expect(m['config']['inbounds'][1]['listen'], '127.0.0.1');
        expect(m['config']['inbounds'][2]['settings']['address'], targets[1]);
      }
      return '{"success":true}';
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(platform, null));
  test(
    'Default appears once, preserves existing choice and respects deletion',
    () async {
      final s = MemoryStore(Simulated([]));
      await s.commit({
        'groups': [
          {'id': 'one', 'url': '', 'nodes': candidates},
        ],
        'selected': nodeId(candidates.last),
      });
      await s.ensureDefault();
      await s.ensureDefault();
      expect(s.imports, 1);
      expect(s.groups.last['url'], feedUrl);
      expect(s.current, candidates.last);
      await s.remove(group: s.groups.last);
      await s.ensureDefault();
      expect(s.imports, 1);
      expect(s.groups.length, 1);
    },
  );
  test(
    'Brand new installs use smart mode and seed even when the network is down',
    () async {
      final s = MemoryStore(Simulated([]));
      await s.ensureDefault();
      expect(s.automatic, true);
      expect(s.defaultPending, true);
    },
  );
  test(
    'Stability wins over one fast result. Recent failures are tried last.',
    () {
      final r = Ranking();
      final a = candidates[0], b = candidates[1], c = candidates[2];
      for (final ms in [70, -1, 860, 60]) {
        r.record(a, ms);
      }
      for (final ms in [122, 130, 133]) {
        r.record(b, ms);
      }
      r.record(c, -1);
      expect(r.compare(b, a), lessThan(0));
      expect(r.compare(a, b, latency: true), lessThan(0));
      final order = r.plan(candidates, null, random: Random(1));
      expect(order.first, b);
      expect(order.last, c);
      expect(order.toSet().length, candidates.length);
      final clone = Ranking()..restore(r.snapshot(candidates));
      expect(clone.of(b)!.samples, [122, 130, 133]);
      clone.of(b)!.checked -= freshMs + 100;
      expect(clone.of(b)!.delay, isNull);
      clone.of(b)!.checked -= lifetimeMs;
      expect(clone.snapshot(candidates).containsKey(nodeId(b)), false);
    },
  );
  test('Rejects local literals and separates each test listener', () {
    for (final addr in [
      '127.0.0.1',
      '192.168.3.2',
      '::1',
      'localhost',
      'router.local',
      '169.254.1.1',
    ]) {
      final o = example(3);
      o['settings']['address'] = addr;
      expect(publicCandidate(o), false);
    }
    final m = probeConfig(candidates.take(2).toList(), [
      31111,
      31112,
    ], targets.first);
    expect(m['routing']['rules'][1]['outboundTag'], m['outbounds'][1]['tag']);
    expect(m['inbounds'][0]['tag'], isNot(m['inbounds'][1]['tag']));
  });
  test(
    'Smart race stops after six, fails over when the first live path is broken',
    () async {
      final check = Simulated([-1, 271]);
      final s = MemoryStore(check)
        ..data['groups'] = [
          {'id': 'one', 'nodes': candidates},
        ];
      await s.action('smart', () => s.test(s.nodes, fastest: true));
      expect(s.alert, isNull);
      expect(s.active, true);
      expect(s.verified, true);
      expect(s.activeDelay, 271);
      expect(s.data['winner'], nodeId(s.current!));
      expect(calls.where((e) => e == 'start').length, 2);
      expect(calls.where((e) => e == 'stop').length, 1);
      expect(check.sizes, [6]);
    },
  );
  test('Three broken live routes leave no active connection', () async {
    final s = MemoryStore(Simulated([-1, -1, -1]))
      ..data['groups'] = [
        {'id': 'one', 'nodes': candidates},
      ];
    await s.action('smart', () => s.test(s.nodes, fastest: true));
    expect(calls.where((e) => e == 'start').length, 3);
    expect(calls.where((e) => e == 'stop').length, 3);
    expect(s.active, false);
    expect(s.verified, false);
    expect(s.data['winner'], isNull);
  });
  test(
    'Smart reconnect keeps group and search boundaries across updates',
    () async {
      final s = MemoryStore(Simulated([201]))
        ..data['groups'] = [
          {'id': 'public', 'nodes': candidates.skip(4).toList()},
          {'id': 'chosen', 'nodes': candidates.take(4).toList()},
        ];
      await s.action(
        'smart',
        () => s.test(
          candidates.take(4).toList(),
          fastest: true,
          selection: {'group': 'chosen'},
        ),
      );
      expect(s.smartPool, candidates.take(4));
      await s.stop();
      await s.commit({
        'scope': {
          'group': 'chosen',
          'ids': [nodeId(candidates[1])],
        },
      });
      expect(s.smartPool, [candidates[1]]);
      await s.remove(group: s.groups.last);
      expect(s.smartPool, isEmpty);
      await s.commit({
        'scope': {'stars': true},
        'favorites': [nodeId(candidates[7])],
      });
      expect(s.smartPool, [candidates[7]]);
    },
  );
  test(
    'Full sweep verifies leaders on a second origin, does not connect',
    () async {
      final check = Simulated([]);
      final s = MemoryStore(check)
        ..data['groups'] = [
          {'id': 'one', 'nodes': candidates},
        ];
      await s.action('test', () => s.test(s.nodes));
      expect(check.sizes, [12, 12, 8, 6]);
      expect(s.completed, 32);
      expect(s.passed, 32);
      expect(
        s.ranking.history.values.where((q) => q.samples.length > 1).length,
        6,
      );
      expect(calls, isEmpty);
      expect(s.active, false);
    },
  );
  test(
    'Cancel preserves partial results and releases the action lock',
    () async {
      final s = MemoryStore(Simulated([], wait: true))
        ..data['groups'] = [
          {'id': 'one', 'nodes': candidates},
        ];
      final future = s.action('test', () => s.test(s.nodes));
      await s.cancelTests();
      await future;
      expect(s.working, false);
      expect(s.passed, 1);
      expect(s.ranking.history.length, 1);
    },
  );
  MemoryStore subscribed(Simulated check) {
    final s = MemoryStore(check);
    s.data.addAll({
      'seedV2': true,
      'healthConsent': true,
      'ready': true,
      'groups': [
        {
          'id': 'feed',
          'url': 'https://subscription.example/profiles',
          'updated': now,
          'nodes': candidates,
        },
      ],
    });
    return s;
  }

  test(
    'Maintenance prepares three routes quietly and reuses a fresh winner',
    () async {
      final check = Simulated([123]);
      final s = subscribed(check);
      expect(s.interval, 5);
      await Future.wait([s.checkAuto(), s.checkAuto(background: true)]);
      expect(check.sizes, [3]);
      expect(s.ranking.history.length, 3);
      expect(s.data['quality'].length, 3);
      expect(s.active, false);
      expect(s.working, false);
      expect(s.alert, isNull);
      expect(calls, isEmpty);
      await s.checkAuto();
      expect(check.sizes, [3]);
      await s.action('smart', () => s.test(s.nodes, fastest: true));
      expect(check.sizes, [
        3,
      ], reason: 'Existing good result skips a second batch');
      expect(s.verified, true);
      expect(s.activeDelay, 123);
      expect(calls.where((m) => m == 'start'), hasLength(1));
    },
  );

  test('Prepared connection failure falls back to fresh candidates', () async {
    final check = Simulated([-1, 202]);
    final s = subscribed(check);
    s.ranking.record(candidates.first, 110);
    await s.action('smart', () => s.test(s.nodes, fastest: true));
    expect(s.verified, true);
    expect(s.activeDelay, 202);
    expect(s.current, isNot(candidates.first));
    expect(check.sizes, [6]);
    expect(calls.where((m) => m == 'stop'), hasLength(1));
  });

  test(
    'Manual mode, no consent and active connections suppress preparation',
    () async {
      final check = Simulated([]);
      final s = subscribed(check);
      s.data['minutes'] = 0;
      await s.checkAuto(background: true);
      s.data.remove('minutes');
      s.data['auto'] = 6;
      expect(s.interval, 360);
      s.data['healthConsent'] = false;
      await s.checkAuto();
      s.data['healthConsent'] = true;
      s.session = {'id': 'active'};
      await s.checkAuto(background: true);
      expect(check.sizes, isEmpty);
      expect(s.active, true);
    },
  );

  test('A foreground action cancels a warmup before using the core', () async {
    final check = Simulated([], wait: true);
    final s = subscribed(check);
    final work = s.checkAuto(background: true);
    expect(check.sizes, [3]);
    var ran = false;
    await s.action('connect', () async {
      ran = true;
      expect(check.canceled, true);
    });
    await work;
    expect(ran, true);
    expect(s.ranking.history, isEmpty);
    expect(s.working, false);
    expect(s.alert, isNull);
  });

  test('Preparation respects scope, local addresses and encryption', () async {
    final check = Simulated([]);
    final s = subscribed(check);
    candidates[0]['settings']['address'] = '127.0.0.1';
    candidates[1]['streamSettings']['security'] = 'none';
    s.data['automatic'] = true;
    s.data['scope'] = {'ids': candidates.take(3).map(nodeId).toList()};
    await s.checkAuto();
    expect(check.sizes, [1]);
    expect(s.ranking.history.keys.single, nodeId(candidates[2]));
    expect(s.data['selected'], isNull);
  });
}
