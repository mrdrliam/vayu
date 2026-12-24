import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'engine.dart';

const feedUrl = 'https://sub.vlessfo.ru/vlessforu/working_configs.txt';
const feedName = 'VLESS FOR U';
const targets = ['cp.cloudflare.com', 'www.gstatic.com'];
const freshMs = 10 * 60 * 1000;
const lifetimeMs = 24 * 60 * 60 * 1000;

// Keep only recent probe durations. A failed trial is -1. Never turn a
// canceled socket into a failure, or penalize a relay for a canceled sweep.
class Quality {
  final List<int> samples;
  int checked;
  int? throughput;
  // Passive lower bound, based on useful traffic rather than synthetic downloads.
  void observe(int bytesPerSecond) {
    if (bytesPerSecond < 32768 || !good) return;
    final previous = throughput ?? bytesPerSecond;
    throughput = max(bytesPerSecond, (previous * .96).round());
    _cost = null;
  }

  Quality({List<int> values = const [], this.checked = 0})
    : samples = List.of(values);
  factory Quality.restore(Json data) =>
      Quality(values: (data['v'] as List).cast<int>(), checked: data['t'])
        ..throughput = data['speed'];
  Json save() => {
    'v': samples,
    't': checked,
    if (throughput != null) 'speed': throughput,
  };
  double? _cost;
  void add(int ms, [int? time]) {
    _cost = null;
    final at = time ?? now;
    if (at - checked > lifetimeMs) {
      samples.clear();
      throughput = null;
    }
    samples.add(ms);
    if (samples.length > 6) samples.removeAt(0);
    checked = at;
  }

  bool get fresh => now - checked < freshMs && checked <= now + 1000;
  int? get delay => fresh ? samples.lastOrNull : null;
  bool get good => (delay ?? -1) >= 0;
  int get successes => samples.where((s) => s >= 0).length;
  double get cost => _cost ??= _score();
  double _score() {
    final times = samples.where((v) => v >= 0).toList()..sort();
    if (times.isEmpty) return 999999;
    final n = times.length;
    final median = (times[n ~/ 2] + times[(n - 1) ~/ 2]) / 2;
    final failureRate = 1 - n / samples.length;
    final streak = samples.reversed.takeWhile((ms) => ms >= 0).length;
    final jitter = (times.last - times.first) / max(1, median);
    final speed = throughput;
    // Lower cost wins. Unknown throughput is neutral and a single fast
    // response cannot represent a sustained, stable route.
    return 200 * median / (median + 350) +
        250 * (1 - min(streak, 4) / 4) +
        200 * failureRate +
        100 * jitter / (1 + jitter) +
        250 * (speed == null ? .5 : 524288 / (524288 + speed));
  }
}

bool encrypted(Json o) =>
    !['vless', 'trojan', 'http', 'socks'].contains(o['protocol']) ||
    ['tls', 'reality'].contains(o['streamSettings']?['security']) ||
    (o['settings']['encryption'] ?? 'none') != 'none';

// Automatic discovery only considers Internet endpoints, never explicit
// local addresses, private ranges or local resolver names in a public feed.
bool publicCandidate(Json o) {
  var host = address(o).toLowerCase().trim();
  if (o['protocol'] == 'wireguard') {
    final uri = Uri.tryParse('udp://$host');
    if (uri == null) return false;
    host = uri.host;
  }
  host = host.replaceFirst(RegExp(r'\.$'), '');
  final ip = InternetAddress.tryParse(host);
  if (ip == null)
    return host.contains('.') &&
        !host.endsWith('.local') &&
        !host.endsWith('.localhost') &&
        !host.endsWith('.internal') &&
        !host.endsWith('.lan') &&
        RegExp(r'^[a-z0-9._-]+$').hasMatch(host) &&
        !RegExp(r'^[\d.]+$').hasMatch(host);
  final b = ip.rawAddress;
  if (ip.isLoopback || ip.isMulticast || ip.isLinkLocal) return false;
  if (b.length == 16) return b.first & 0xe0 == 0x20;
  return ![0, 10, 127].contains(b[0]) &&
      b[0] < 224 &&
      !(b[0] == 192 && b[1] == 168) &&
      !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
      !(b[0] == 100 && b[1] >= 64 && b[1] <= 127);
}

class Ranking {
  String network = 'default';
  final _profiles = <String, Map<String, Quality>>{};
  Map<String, Quality> get history => _profiles[network] ??= {};
  String? winner(Json data) =>
      network == 'default' ? data['winner'] : data['winner.' + network];
  void restore(Json saved) {
    for (final e in saved.entries) {
      final q = Quality.restore(e.value);
      if (q.samples.isNotEmpty && now - q.checked < lifetimeMs) {
        final parts = e.key.split('|');
        final name = parts.length == 1 ? 'default' : parts.first;
        (_profiles[name] ??= {})[parts.last] = q;
      }
    }
  }

  Json snapshot(Iterable<Json> list) {
    final ids = list.map(nodeId).toSet();
    final out = <String, dynamic>{};
    _profiles.forEach((net, book) {
      book.removeWhere(
        (k, v) => !ids.contains(k) || now - v.checked >= lifetimeMs,
      );
      for (final e in book.entries) {
        out[net == 'default' ? e.key : net + '|' + e.key] = e.value.save();
      }
    });
    return out;
  }

  Quality? of(Json node) => history[nodeId(node)];
  void record(Json node, int ms) =>
      (history[nodeId(node)] ??= Quality()).add(ms);
  int compare(Json a, Json b, {bool latency = false}) {
    double value(Json n) {
      final q = of(n);
      if (q == null || q.delay == null) return 100000;
      if (!q.good) return 200000;
      return latency ? q.delay!.toDouble() : q.cost;
    }

    final v = value(a).compareTo(value(b));
    return v == 0 ? nodeId(a).compareTo(nodeId(b)) : v;
  }

  List<Json> alternatives(Json primary, List<Json> eligible) {
    final seen = {address(primary).toLowerCase()};
    final verified =
        eligible
            .where(
              (o) =>
                  nodeId(o) != nodeId(primary) &&
                  of(o)?.good == true &&
                  publicCandidate(o) &&
                  encrypted(o),
            )
            .toList()
          ..sort(compare);
    return verified
        .where((o) => seen.add(address(o).toLowerCase()))
        .take(2)
        .toList();
  }

  List<Json> plan(List<Json> pool, String? last, {Random? random}) {
    // Recent winners first, then sample different transports and hosts
    // before repeating one provider. Defer recently failed nodes.
    final recent = <Json>[], unknown = <Json>[], failed = <Json>[];
    for (final n in pool) {
      final q = of(n);
      if (q == null || now - q.checked >= lifetimeMs) {
        unknown.add(n);
      } else if (q.good || (q.delay == null && q.samples.last >= 0)) {
        recent.add(n);
      } else if (q.delay == null) {
        unknown.add(n);
      } else {
        failed.add(n);
      }
    }
    recent.sort((a, b) {
      double score(Json n) =>
          of(n)!.cost + (of(n)!.fresh ? 0 : 900) - (nodeId(n) == last ? 35 : 0);
      return score(a).compareTo(score(b));
    });
    unknown.shuffle(random);
    final byKind = <String, List<Json>>{};
    for (final n in unknown) {
      (byKind[transport(n)] ??= []).add(n);
    }
    final order = <Json>[...recent.take(4)];
    final kinds = byKind.values.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final k in kinds.take(4)) {
      order.add(k.removeLast());
    }
    order.addAll(recent.skip(4));
    final tail = kinds.expand((l) => l).toList()..shuffle(random);
    order.addAll(tail);
    final seen = <String>{};
    final repeat = <Json>[];
    final distinct = order.where((n) {
      if (seen.add(address(n))) return true;
      repeat.add(n);
      return false;
    }).toList();
    return [...distinct, ...repeat, ...failed];
  }
}

// Fixed-destination loopback tunnels accept no proxy commands and cannot
// forward to an arbitrary host. Each tag maps to exactly one candidate.
Json probeInbound(String tag, int port, String host) => {
  'tag': tag,
  'protocol': 'tunnel',
  'listen': '127.0.0.1',
  'port': port,
  'settings': {'address': host, 'port': 443, 'network': 'tcp'},
};
Json probeConfig(List<Json> batch, List<int> ports, String host) => {
  'log': {'loglevel': 'none'},
  'inbounds': [
    for (var i = 0; i < batch.length; i++)
      probeInbound('test$i', ports[i], host),
  ],
  'outbounds': [
    for (var i = 0; i < batch.length; i++) {...batch[i], 'tag': 'candidate$i'},
  ],
  'routing': {
    'rules': [
      for (var i = 0; i < batch.length; i++)
        {
          'type': 'field',
          'inboundTag': ['test$i'],
          'outboundTag': 'candidate$i',
        },
    ],
  },
};

class HealthCheck {
  bool canceled = false;
  Completer<void>? _endBatch;
  void finishBatch() {
    final signal = _endBatch;
    if (signal != null && !signal.isCompleted) signal.complete();
  }

  final Set<Socket> _open = {};
  void cancel() {
    canceled = true;
    finishBatch();
    _closeSockets();
  }

  void _closeSockets() {
    for (final sock in _open.toList()) {
      sock.destroy();
    }
  }

  Future<int> measure(int port, String host, Duration limit) async {
    if (canceled) return -1;
    final clock = Stopwatch()..start();
    Socket? socket;
    bool ended = false;
    Future<int> run() async {
      final raw = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: limit,
      );
      if (ended || canceled) {
        raw.destroy();
        return -1;
      }
      socket = raw;
      _open.add(raw);
      final tls = await SecureSocket.secure(
        raw,
        host: host,
        supportedProtocols: ['http/1.1'],
      );
      _open.remove(raw);
      if (ended || canceled) {
        tls.destroy();
        return -1;
      }
      socket = tls;
      _open.add(tls);
      tls.add(
        ascii.encode(
          'GET /generate_204 HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n',
        ),
      );
      await tls.flush();
      var head = '';
      await for (final block in tls) {
        if (head.length + block.length > 16384) return -1;
        head += latin1.decode(block);
        if (head.contains('\r\n\r\n')) {
          final valid = RegExp(r'^HTTP/1\.[01] 204(?: |\r)').hasMatch(head);
          return valid ? max(1, clock.elapsedMilliseconds) : -1;
        }
      }
      return -1;
    }

    try {
      return await run().timeout(limit);
    } on Exception {
      return -1;
    } finally {
      ended = true;
      _open.remove(socket);
      socket?.destroy();
    }
  }

  // One temporary core at a time. Never start, stop, or mutate the user's
  // VPN during discovery. Release it before asking the OS for VPN consent.
  Future<void> batch(
    List<Json> group, {
    required bool quick,
    required void Function(Json, int) result,
    String host = 'cp.cloudflare.com',
  }) async {
    if (canceled || group.isEmpty) return;
    final ports =
        ((await invoke('getFreePorts', {
                  'count': group.length,
                  'excludePorts': [10808],
                }))['ports']
                as List)
            .cast<int>();
    if (canceled) return;
    final config = probeConfig(group, ports, host);
    try {
      await invoke('runXray', {'xrayJson': jsonEncode(config)});
    } on Problem {
      // Do not shut down a foreign or already active instance.
      if ((await invoke('getXrayState'))['running'] == true) rethrow;
      if (group.length == 1) {
        if (!canceled) result(group.first, -1);
        return;
      }
      final half = group.length ~/ 2;
      await batch(
        group.sublist(0, half),
        quick: quick,
        result: result,
        host: host,
      );
      await batch(
        group.sublist(half),
        quick: quick,
        result: result,
        host: host,
      );
      return;
    }
    final end = _endBatch = Completer<void>();
    Timer? grace;
    var finish = false, idx = 0;
    final deadline = quick
        ? const Duration(milliseconds: 3300)
        : const Duration(seconds: 4);
    Future<void> worker() async {
      while (idx < group.length && !canceled && !finish) {
        final i = idx++;
        final ms = await measure(ports[i], host, deadline);
        if (canceled || finish) return;
        result(group[i], ms);
        if (quick && ms >= 0) {
          grace ??= Timer(const Duration(milliseconds: 420), () {
            finish = true;
            finishBatch();
            _closeSockets();
          });
        }
      }
    }

    try {
      final pool = Future.wait(
        List.generate(min(6, group.length), (_) => worker()),
      );
      await Future.any<void>([pool.then<void>((_) {}), end.future]);
    } finally {
      finish = true;
      _endBatch = null;
      grace?.cancel();
      _closeSockets();
      await invoke('stopXray');
    }
  }

  Future<int> verify(List<int> ports) async {
    // Give a different endpoint the first chance after the ranking probe.
    final first = await measure(
      ports[1],
      targets[1],
      const Duration(milliseconds: 3200),
    );
    if (first >= 0 || canceled) return first;
    return measure(ports[0], targets[0], const Duration(seconds: 4));
  }
}
