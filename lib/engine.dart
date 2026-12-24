import 'dart:typed_data';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:zxing2/qrcode.dart';

typedef Json = Map<String, dynamic>;
MethodChannel platform = const MethodChannel('vayu/native');
String hash(String s) =>
    sha256.convert(utf8.encode(s)).toString().substring(0, 24);
int get now => DateTime.now().millisecondsSinceEpoch;
String clean(String name) => String.fromCharCodes(
  name
      .replaceAll(RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]'), ' ')
      .trim()
      .runes
      .take(110),
);
String decode64(String text) => utf8
    .decode(base64.decode(base64.normalize(text.replaceAll(RegExp(r'\s'), ''))))
    .trim();
const protocols = {
  'vless',
  'vmess',
  'trojan',
  'shadowsocks',
  'socks',
  'hysteria',
  'http',
  'wireguard',
};
// Outbounds are treated as immutable after parsing.
final _ids = Expando<String>();
String nodeId(Json o) => _ids[o] ??= hash(jsonEncode({...o}..remove('tag')));
String address(Json o) => o['protocol'] == 'wireguard'
    ? o['settings']['peers'].first['endpoint']
    : o['settings']?['address']?.toString() ?? '';
String title(Json o) {
  final name = clean((o['tag'] ?? '').toString());
  return name.isEmpty || name == 'proxy' ? address(o) : name;
}

String proto(Json o) => o['protocol'] == 'hysteria'
    ? 'Hysteria2'
    : o['protocol'].toString().toUpperCase();
String transport(Json o) {
  if (o['protocol'] == 'wireguard') return 'WireGuard  ·  UDP';
  final s = o['streamSettings'] ?? {};
  String net = (s['network'] ?? 'tcp').toString().toUpperCase();
  return [
    proto(o),
    if (net != 'HYSTERIA') net == 'RAW' ? 'TCP' : net,
    if (['reality', 'tls'].contains(s['security']))
      (s['security'] as String).toUpperCase(),
  ].join('  ·  ');
}

class Problem implements Exception {
  final String key;
  Problem(this.key);
}

String envelope(String method, [Json args = const {}]) =>
    jsonEncode({'apiVersion': 3, 'method': method, 'payload': args});
Future<Json> invoke(String method, [Json args = const {}]) async {
  final raw = await platform.invokeMethod<String>(
    'invoke',
    envelope(method, args),
  );
  final result = jsonDecode(raw!);
  if (result['success'] != true) throw Problem('core');
  return result['data'] ?? {};
}

Json legacyVMess(String text) {
  final v = jsonDecode(decode64(text.substring(8).split('#').first));
  if ((v['aid'] ?? 0).toString() != '0' ||
      (v['type'] == 'http' && v['net'] == 'tcp'))
    throw Problem('format');
  final stream = <String, dynamic>{
    'network': switch (v['net']) {
      '' || null || 'tcp' => 'raw',
      'ws' => 'ws',
      'grpc' => 'grpc',
      'httpupgrade' => 'httpupgrade',
      'xhttp' => 'xhttp',
      _ => throw Problem('format'),
    },
  };
  if (v['tls'] == 'tls') {
    stream.addAll({
      'security': 'tls',
      'tlsSettings': {
        'serverName': [
          v['sni'],
          v['host'],
          v['add'],
        ].firstWhere((e) => e != null && e != ''),
        if ((v['fp'] ?? '') != '') 'fingerprint': v['fp'],
        if ((v['alpn'] ?? '') != '') 'alpn': v['alpn'].toString().split(','),
      },
    });
  } else if ((v['tls'] ?? '') != '' && v['tls'] != 'none') {
    throw Problem('format');
  }
  final net = stream['network'];
  if (net == 'grpc') {
    stream['grpcSettings'] = {
      'serviceName': v['path'] ?? '',
      'multiMode': v['type'] == 'multi',
    };
  } else if (net != 'raw') {
    stream[net + 'Settings'] = {
      'path': v['path'] ?? '/',
      if ((v['host'] ?? '') != '') 'host': v['host'],
    };
  }
  return {
    'tag': v['ps'] ?? v['add'],
    'protocol': 'vmess',
    'settings': {
      'address': v['add'],
      'port': int.parse(v['port'].toString()),
      'id': v['id'],
      'security': (v['scy'] ?? '') == '' ? 'auto' : v['scy'],
    },
    'streamSettings': stream,
  };
}

// Copy only node material into the parser. Subscription-supplied environment,
// local listeners, logging, API, routing and process settings are never applied.
Json migrate(Map obj) {
  final out = <String, dynamic>{
    for (final key in ['tag', 'protocol', 'settings', 'streamSettings', 'mux'])
      if (obj.containsKey(key)) key: obj[key],
  };
  if (!protocols.contains(out['protocol'])) throw Problem('format');
  final s = out['settings'];
  final list = s?['vnext'] ?? s?['servers'];
  if (list is List) {
    final entry = list.single as Map;
    final user = entry['users'] as List?;
    out['settings'] = {
      ...(Map.from(entry)..remove('users')),
      if (user != null) ...(user.single as Map),
    };
  }
  return out;
}

Future<({List<Json> nodes, int rejected})> parseNodes(
  String source, {
  bool Function()? canceled,
}) async {
  if (source.length > 2097152) throw Problem('size');
  var body = source.trim();
  if (!body.contains('://') && !body.startsWith('{') && !body.startsWith('[')) {
    try {
      body = decode64(body);
    } catch (_) {
      throw Problem('format');
    }
  }
  final candidates = <String>[];
  int rejected = 0;
  if (body.startsWith('{') || body.startsWith('[')) {
    dynamic data = jsonDecode(body);
    for (final m in data is List ? data : [data]) {
      if (m is! Map) {
        rejected++;
        continue;
      }
      for (final out in m['outbounds'] is List ? m['outbounds'] : [m]) {
        if (out is Map &&
            ['freedom', 'blackhole', 'dns'].contains(out['protocol']))
          continue;
        try {
          candidates.add(
            jsonEncode({
              'outbounds': [migrate(out)],
            }),
          );
        } catch (_) {
          rejected++;
        }
      }
    }
  } else {
    for (var line in const LineSplitter().convert(body)) {
      line = line.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.startsWith('{')) {
        rejected++;
        continue;
      }
      if (line.startsWith('vmess://') && !line.contains('@')) {
        try {
          line = jsonEncode({
            'outbounds': [legacyVMess(line)],
          });
        } catch (_) {
          rejected++;
          continue;
        }
      }
      if (!line.startsWith('{') &&
          !RegExp(
            '^(vless|vmess|trojan|ss|socks|hy2|hysteria2)://',
          ).hasMatch(line)) {
        rejected++;
        continue;
      }
      candidates.add(line);
    }
  }
  if (candidates.length > 1500) throw Problem('size');
  final unique = <String, Json>{};
  for (final input in candidates) {
    if (canceled?.call() == true) throw Problem('cancelled');
    if (input.length > 65536) {
      rejected++;
      continue;
    }
    try {
      Json o;
      if (input.startsWith('{')) {
        // Keep supported client transport details, even when the link
        // representation cannot round-trip them (e.g. WireGuard).
        o = jsonDecode(input)['outbounds'].single;
        if (!protocols.contains(o['protocol']) || o['settings'] is! Map)
          throw Problem('format');
        if (o['protocol'] == 'wireguard') {
          o['settings']['noKernelTun'] = true;
          final peers = o['settings']['peers'];
          if (peers is! List ||
              peers.isEmpty ||
              peers.any((p) => p is! Map || p['endpoint'] is! String))
            throw Problem('format');
        } else if (o['settings']['address'] is! String ||
            o['settings']['port'] is! int) {
          throw Problem('format');
        }
      } else {
        final reply = await invoke('convertShareLinksToXrayJson', {
          'text': input,
        });
        o = Json.from(reply['outbounds'].single);
      }
      if (!protocols.contains(o['protocol']) ||
          address(o).isEmpty ||
          RegExp(
            r'"(certificateFile|keyFile|certificates|dialerProxy|sockopt|proxySettings|sendThrough|reverse|allowInsecure|insecure|masterKeyLog|pinnedPeerCertificateChainSha256|logFile|file|unix|env|finalMaskFile)"\s*:',
            caseSensitive: false,
          ).hasMatch(jsonEncode(o)))
        throw Problem('format');
      if (input.startsWith('{')) {
        await invoke('testXray', {
          'xrayJson': jsonEncode({
            'log': {'loglevel': 'none'},
            'outbounds': [o],
          }),
        });
      }
      o['tag'] = title(o);
      unique[nodeId(o)] = o;
    } on Problem {
      rejected++;
    } on FormatException {
      rejected++;
    } on StateError {
      rejected++;
    } on TypeError {
      rejected++;
    } on NoSuchMethodError {
      rejected++;
    }
  }
  if (unique.isEmpty) throw Problem('format');
  return (nodes: unique.values.toList(), rejected: rejected);
}

class FeedResponse {
  final String? text;
  final String? info;
  final String? etag;
  final String? modified;
  const FeedResponse(this.text, {this.info, this.etag, this.modified});
}

Future<FeedResponse> fetchSubscription(
  String url,
  String agent, [
  String authorization = '',
  Json? previous,
  void Function(HttpClient)? onClient,
]) async {
  var uri = Uri.parse(url);
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = agent;
  onClient?.call(client);
  Future<FeedResponse> read() async {
    for (int i = 0; i < 4; i++) {
      if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty)
        throw Problem('https');
      final req = await client.getUrl(uri);
      req.followRedirects = false;
      if (authorization.isNotEmpty)
        req.headers.set('Authorization', authorization);
      final etag = previous?['etag'];
      final modified = previous?['modified'];
      if (etag is String) req.headers.set('If-None-Match', etag);
      if (modified is String) req.headers.set('If-Modified-Since', modified);
      final res = await req.close();
      if (res.isRedirect && res.headers.value('location') != null) {
        final next = uri.resolve(res.headers.value('location')!);
        if (next.origin != uri.origin) throw Problem('redirect');
        uri = next;
        continue;
      }
      FeedResponse response(String? text) => FeedResponse(
        text,
        info: res.headers.value('subscription-userinfo'),
        etag: res.headers.value('etag'),
        modified: res.headers.value('last-modified'),
      );
      if (res.statusCode == 304 && (etag != null || modified != null)) {
        return response(null);
      }
      if (res.statusCode != 200) throw Problem('http');
      final bytes = BytesBuilder(copy: false);
      await for (final block in res) {
        if (bytes.length + block.length > 2097152) throw Problem('size');
        bytes.add(block);
      }
      return response(utf8.decode(bytes.takeBytes()));
    }
    throw Problem('redirect');
  }

  try {
    return await read().timeout(const Duration(seconds: 25));
  } finally {
    client.close(force: true);
  }
}

Future<String?> pickQR() async {
  final bytes = await platform.invokeMethod<Uint8List>('pick');
  if (bytes == null) return null;
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  if (descriptor.width * descriptor.height > 40000000) {
    descriptor.dispose();
    buffer.dispose();
    throw Problem('size');
  }
  final codec = await descriptor.instantiateCodec(
    targetWidth: descriptor.width.clamp(1, 1800),
  );
  final image = (await codec.getNextFrame()).image;
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final width = image.width, height = image.height;
  image.dispose();
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  final raw = data!.buffer.asInt32List();
  return compute((List<dynamic> a) {
    final source = RGBLuminanceSource(a[0], a[1], a[2]);
    return QRCodeReader().decode(BinaryBitmap(HybridBinarizer(source))).text;
  }, [width, height, raw]);
}

const proxyPort = 10808;
const proxyEndpoint = '127.0.0.1:$proxyPort';

Json runtimeConfig(Json o, int metrics, bool tun, {bool directIran = false}) {
  final primary = <String, dynamic>{
    'tag': 'in',
    if (tun) ...{
      'protocol': 'tun',
      'settings': {'name': 'vayu', 'mtu': 1500},
    } else ...{
      'listen': '127.0.0.1',
      'port': proxyPort,
      'protocol': 'socks',
      'settings': {'udp': true, 'ip': '127.0.0.1', 'auth': 'noauth'},
    },
    // TUN normally sees only a destination IP. Inspect the visible hostname
    // for the routing decision without rewriting the actual destination.
    if (directIran)
      'sniffing': {
        'enabled': true,
        'destOverride': ['http', 'tls', 'quic'],
        'routeOnly': true,
      },
  };
  return {
    'log': {'loglevel': 'none'},
    'stats': {},
    'policy': {
      'system': {'statsInboundDownlink': true, 'statsInboundUplink': true},
    },
    'metrics': {'listen': '127.0.0.1:$metrics'},
    'inbounds': <Json>[primary],
    // Unmatched connections and health checks always use the first outbound.
    'outbounds': <Json>[
      {...o, 'tag': 'proxy'},
      if (directIran) {'tag': 'direct-ir', 'protocol': 'freedom'},
    ],
    if (directIran)
      'routing': {
        'domainStrategy': 'AsIs',
        'rules': [
          for (final match in [
            {
              'domain': ['geosite:ir'],
            },
            {
              'ip': ['geoip:ir'],
            },
          ])
            {
              'type': 'field',
              'inboundTag': ['in'],
              ...match,
              'outboundTag': 'direct-ir',
            },
        ],
      },
  };
}

// All rules specific to Iran must precede the catch-all. Never fall
// back to freedom when every relay fails.
void configureFailover(Json cfg, List<Json> backups) {
  if (backups.isEmpty) return;
  final tags = ['proxy', 'spare1', 'spare2'].take(1 + backups.length).toList();
  for (int i = 1; i < tags.length; i++) {
    (cfg['outbounds'] as List).add(<String, dynamic>{
      ...backups[i - 1],
      'tag': tags[i],
    });
  }
  cfg['observatory'] = {
    'subjectSelector': tags,
    'probeURL': 'https://cp.cloudflare.com/generate_204',
    'probeInterval': '45s',
    'enableConcurrency': true,
  };
  final routing = cfg['routing'] as Json? ?? {};
  cfg['routing'] = {
    ...routing,
    'rules': [
      ...?routing['rules'] as List?,
      {
        'type': 'field',
        'inboundTag': ['in', 'health0', 'health1'],
        'balancerTag': 'smart',
      },
    ],
    'balancers': [
      {
        'tag': 'smart',
        'selector': tags,
        'fallbackTag': 'proxy',
        'strategy': {
          'type': 'leastload',
          'settings': {
            'expected': 1,
            'costs': [
              {'match': 'spare1', 'value': 4096},
              {'match': 'spare2', 'value': 65536},
            ],
          },
        },
      },
    ],
  };
}

// Mirror leastload's delay * sqrt(cost) to show the preferred route for
// new flows. Existing TCP sessions can still use the previous outbound.
int preferredRelay(Json statuses, int count) {
  var selected = -1;
  num cost = double.infinity;
  for (int i = 0; i < count && i < 3; i++) {
    final status = statuses[['proxy', 'spare1', 'spare2'][i]];
    if (status?['alive'] != true) continue;
    final value = (status['delay'] as num? ?? 0) * [1, 64, 256][i];
    if (value < cost) {
      selected = i;
      cost = value;
    }
  }
  return selected;
}

Future<List<int>> totals(int port, {void Function(Json)? observed}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(milliseconds: 700)
    ..findProxy = (_) => 'DIRECT';
  try {
    final r = await client.getUrl(
      Uri.parse('http://127.0.0.1:$port/debug/vars'),
    );
    r.followRedirects = false;
    final res = await r.close();
    final doc = jsonDecode(
      await utf8.decoder.bind(res).join().timeout(const Duration(seconds: 2)),
    );
    final statuses = doc['observatory'];
    if (statuses is Json && statuses.isNotEmpty) observed?.call(statuses);
    final v = doc['stats']['inbound']['in'];
    return [v['downlink'] as int, v['uplink'] as int];
  } finally {
    client.close(force: true);
  }
}
