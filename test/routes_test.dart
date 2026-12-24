import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:vayu/engine.dart';
import 'package:vayu/health.dart';

Json relay(String host) => {
  'protocol': 'vless',
  'settings': {'address': host, 'port': 443},
  'streamSettings': {'security': 'tls'},
};
void main() {
  test(
    'Quality is scoped to the physical network and learns from normal traffic',
    () {
      final a = relay('one.example'), b = relay('two.example');
      final r = Ranking()..network = 'wifi';
      r.record(a, 100);
      r.record(b, 100);
      r.of(a)!.observe(2 << 20);
      r.of(b)!.observe(48000);
      expect(r.compare(a, b), lessThan(0));
      r.network = 'mobile';
      expect(r.of(a), isNull);
      r.record(b, -1);
      final copy = Ranking()
        ..restore(r.snapshot([a, b]))
        ..network = 'mobile';
      expect(copy.of(b)!.good, isFalse);
      copy.network = 'wifi';
      expect(copy.of(b)!.good, isTrue);
      expect(copy.of(a)!.throughput, 2 << 20);
    },
  );
  test(
    'Failover keeps the group, encrypted relays and Iran precedence',
    () async {
      final a = relay('one.example'),
          b = relay('two.example'),
          c = relay('three.example');
      final invalid = relay('localhost'),
          plain = relay('plain.example')..remove('streamSettings');
      final r = Ranking();
      for (final n in [a, b, c, invalid, plain]) {
        r.record(n, 90);
      }
      expect(r.alternatives(a, [a, invalid, b, plain]), [b]);
      final cfg = runtimeConfig(a, 51111, false, directIran: true);
      configureFailover(cfg, []);
      expect(cfg.containsKey('observatory'), false);
      configureFailover(cfg, [b, c]);
      final routing = cfg['routing'];
      expect(routing['rules'].first['outboundTag'], 'direct-ir');
      expect(routing['rules'].last['balancerTag'], 'smart');
      expect(routing['balancers'].single['fallbackTag'], 'proxy');
      expect(cfg['observatory']['subjectSelector'], [
        'proxy',
        'spare1',
        'spare2',
      ]);
      final dir = Platform.environment['VAYU_SHOTS'];
      if (dir != null)
        await File(dir + '/failover.json').writeAsString(jsonEncode(cfg));
      expect(
        preferredRelay({
          'proxy': {'alive': false},
          'spare1': {'alive': true, 'delay': 75},
        }, 2),
        1,
      );
      expect(
        preferredRelay({
          'proxy': {'alive': true, 'delay': 150},
          'spare1': {'alive': true, 'delay': 75},
        }, 2),
        0,
      );
      expect(
        preferredRelay({
          'proxy': {'alive': false},
        }, 1),
        -1,
      );
    },
  );
}
