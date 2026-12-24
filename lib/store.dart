import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'engine.dart';
import 'health.dart';
import 'releases.dart';
import 'platform/host.dart';

part 'maintenance.dart';
part 'integration.dart';
part 'updates.dart';

String bytes(num? value) {
  if (value == null) return '—';
  var x = value.toDouble();
  var i = 0;
  while (x >= 1024 && i < 4) {
    i++;
    x /= 1024;
  }
  return x.toStringAsFixed(i == 0 || x >= 100 ? 0 : 1) +
      ' ' +
      ['B', 'KB', 'MB', 'GB', 'TB'][i];
}

class Vayu extends ChangeNotifier {
  Json data = {
    'groups': [],
    'favorites': [],
    'language': 'fa',
    'dns': '1.1.1.1',
    'minutes': 5,
    'agent': 'Vayu/0.4',
    'system': false,
  };
  Json? session;
  Future<void> Function()? toggle;
  bool loginEnabled = false, _speedDirty = false, _recovering = false;
  Timer? _networkDebounce, _updateTimer;
  Json? _sleepingSession;
  bool _resumeNetwork = false;
  late final releases = ReleaseClient(host);
  Release? release;
  File? package;
  int? progress;
  bool checking = false;
  DateTime? lastReleaseCheck;
  bool releaseCheckFailed = false;
  int _nextUpdate = 0;
  String? busy;
  bool loaded = false,
      locked = false,
      stale = false,
      fetching = false,
      cancel = false,
      disposed = false;
  int completed = 0, all = 0;
  int? down, up, rx, tx;
  Timer? _statsTimer, _feedTimer, _ageTimer;
  AppLifecycleListener? _lifecycle;
  bool _visible = true;
  bool _headless = false;
  Future<void>? _maintenance;
  HealthCheck? _backgroundCheck;
  Future<void>? _probing;
  HttpClient? _downloading;
  int _generation = 0;
  bool _scheduling = false;
  int? _scheduled;
  int get interval {
    final minutes = data['minutes'];
    if (minutes is int) return minutes;
    final old = data['auto'];
    return old is int && old > 0 ? old * 60 : 5;
  }

  bool get prepare =>
      interval > 0 && data['healthConsent'] == true && data['ready'] == true;

  final AppHost host;
  bool get mobile => host.mobile;
  bool get directIran => data['directIran'] == true;
  String get macDns => switch (data['macDns']) {
    '1.1.1.1' || '8.8.8.8' || 'original' => data['macDns'] as String,
    _ => 'auto',
  };
  Vayu({AppHost? host}) : host = host ?? AppHost.detect();
  final Ranking ranking = Ranking();
  HealthCheck? _checks;
  Completer<void>? _sweep;
  int passed = 0;
  bool verifying = false, rechecking = false;
  bool get discovering => busy == 'smart' || busy == 'test';
  bool get defaultPending =>
      groups.any((g) => g['url'] == feedUrl && (g['nodes'] as List).isEmpty);
  bool get automatic => data['automatic'] == true;
  Json get scope => data['scope'] ?? <String, dynamic>{};
  List<Json> get smartPool {
    final id = scope['group'];
    final matches = (scope['ids'] as List?)?.toSet();
    final group = groups.where((g) => g['id'] == id).firstOrNull;
    if (id != null && group == null) return [];
    final base = group == null ? nodes : (group['nodes'] as List).cast<Json>();
    return base
        .where(
          (o) =>
              (scope['stars'] != true || favorite(o)) &&
              (matches == null || matches.contains(nodeId(o))),
        )
        .toList();
  }

  bool get verified => active && (session?['checked'] ?? 0) > now - freshMs;
  int? get activeDelay => verified ? session!['ms'] : null;
  HealthCheck newCheck() => HealthCheck();

  Future<void> cancelTests() async {
    if (!discovering || active) return;
    cancel = true;
    _checks?.cancel();
    update();
    await _sweep?.future;
  }

  Future<void> ensureDefault() async {
    if (data['seedV2'] == true || active || locked || working) return;
    if (groups.any((g) => g['url'] == feedUrl)) {
      await action('seed', () => commit({'seedV2': true}));
      return;
    }
    await action('seed', () async {
      final group = <String, dynamic>{
        'id': hash(feedUrl),
        'url': feedUrl,
        'name': feedName,
        'updated': 0,
        'info': '',
        'nodes': <Json>[],
      };
      await commit({
        'seedV2': true,
        'groups': [...groups, group],
        if (nodes.isEmpty) 'automatic': true,
        if (nodes.isEmpty) 'scope': {'group': group['id']},
      });
      // A failed first fetch already has a retry button. Do not fetch
      // twice during startup or interrupt the user with a background error.
      try {
        await importText(feedUrl, replace: group, silent: true);
      } catch (_) {
        if (groups.any((g) => identical(g, group))) {
          await _install(group, {
            ...group,
            'failures': 1,
            'retryAt': now + 5 * 60000,
          });
        }
      }
    });
  }

  Future<void> retryDefault() =>
      action('refresh', () => importText(feedUrl, silent: true));

  String? alert;
  bool get fa => data['language'] == 'fa';
  String t(String p, String en) => fa ? p : en;
  List<Json> get groups => (data['groups'] as List).cast<Json>();
  List? _source;
  List<Json> _cached = [];
  Map<String, Json> _index = {};
  final Map<String, int> _names = {};
  String subtitle(Json o) {
    final mode = transport(o);
    if ((_names[title(o)] ?? 0) <= 1) return mode;
    return '#${nodeId(o).substring(0, 5).toUpperCase()}  ·  $mode';
  }

  List<Json> get nodes {
    if (!identical(_source, data['groups'])) {
      _source = data['groups'];
      _index = {
        for (final g in groups)
          for (final Json o in g['nodes']) nodeId(o): o,
      };
      _cached = _index.values.toList(growable: false);
      _names.clear();
      for (final n in _cached) {
        _names.update(title(n), (v) => v + 1, ifAbsent: () => 1);
      }
    }
    return _cached;
  }

  Json? get current {
    final list = nodes;
    return _index[data['selected']] ?? list.firstOrNull;
  }

  bool get active => session != null;
  bool get working => busy != null;
  String get mode =>
      session?['mode'] ?? data['mode'] ?? (mobile ? 'tun' : 'proxy');
  bool get tun => mode == 'tun';
  bool get system => host.systemProxy && !tun && data['system'] == true;
  Future<void> setMode(String value) async {
    if (active || working || locked || mode == value || stale) return;
    if (value != 'tun' && value != 'proxy') return;
    await option({'mode': value});
  }

  bool favorite(Json n) => data['favorites'].contains(nodeId(n));
  String get duration {
    var secs = active ? max(0, (now - (session!['start'] as int)) ~/ 1000) : 0;
    return [
      secs ~/ 3600,
      secs ~/ 60 % 60,
      secs % 60,
    ].map((e) => e.toString().padLeft(2, '0')).join(':');
  }

  String err(Object e) {
    final k = e is Problem
        ? e.key
        : e is PlatformException
        ? e.code
        : '';
    if (e is SocketException ||
        e is TimeoutException ||
        e is HandshakeException ||
        e is HttpException ||
        k == 'http')
      return t(
        'دریافت اشتراک ناموفق بود. اینترنت و آدرس را بررسی کن.',
        'Download failed. Check your connection and URL.',
      );
    if (e is FormatException || k == 'format')
      return t(
        'کانفیگ سازگار پیدا نشد. لینک یا فایل را بررسی کن.',
        'No compatible profiles found. Check the link or file.',
      );
    return switch (k) {
      'permission' => t(
        'اجازهٔ VPN داده نشد. برای تلاش دوباره روی اتصال بزن.',
        'VPN permission denied. Tap Connect to try again.',
      ),
      'tunAccess' => t(
        host == AppHost.windows
            ? 'برای TUN دسترسی مدیر ویندوز لازم است. حالت Proxy بدون آن کار می‌کند.'
            : 'برای TUN دسترسی شبکهٔ لینوکس و /dev/net/tun لازم است. می‌توانی از Proxy استفاده کنی.',
        host == AppHost.windows
            ? 'TUN needs Windows administrator rights. Proxy works without elevation.'
            : 'TUN needs Linux CAP_NET_ADMIN and /dev/net/tun. Try Proxy instead.',
      ),
      'tunConflict' => t(
        'تونل دیگری فعال است. آن را قطع کن یا در وایو از Proxy استفاده کن.',
        'Another tunnel is active. Disconnect it or use Proxy in Vayu.',
      ),
      'tunAuth' => t(
        'اجازهٔ مدیر برای TUN داده نشد. می‌توانی از Proxy استفاده کنی.',
        'Administrator approval was not granted. Proxy is also available.',
      ),
      'tun' => t(
        'تونل مک راه‌اندازی نشد. شبکه و تداخل با VPN دیگر را بررسی کن.',
        'Could not start TUN. Check your network and other VPNs.',
      ),
      'network' => t(
        'شبکه تغییر کرد. تونل قطع شد. دوباره وصل شو.',
        'Network changed. TUN stopped. Reconnect to continue.',
      ),
      'proxy' => t(
        'تغییر پراکسی ممکن نشد. دسترسی و تنظیمات پراکسی مک را بررسی کن.',
        'Check macOS proxy permissions and any existing proxy settings.',
      ),
      'size' => t(
        'فایل یا فهرست بیش از حد بزرگ است.',
        'File or list is too large.',
      ),
      'https' || 'redirect' => t(
        'لینک مستقیم HTTPS لازم است.',
        'Use a direct HTTPS subscription URL.',
      ),
      'core' => t(
        'هسته راه‌اندازی نشد. تنظیمات سرور و پورت را بررسی کن.',
        'Core failed. Check the profile and local port.',
      ),
      'duplicate' => t(
        'این سرور از قبل در فهرست است.',
        'This server is already saved.',
      ),
      'disconnect' => t('اول اتصال را قطع کن.', 'Disconnect first.'),
      'qr' => t(
        'تصویر QR خوانده نشد. یک تصویر واضح انتخاب کن.',
        'Could not read the QR image. Choose a clearer one.',
      ),
      'vault' ||
      'native' => t('ذخیرهٔ امن در دسترس نیست.', 'Secure storage unavailable.'),
      _ => t(
        'عملیات انجام نشد. دوباره امتحان کن.',
        'Operation failed. Please try again.',
      ),
    };
  }

  void update() {
    if (disposed || _headless) return;
    if (_lifecycle != null) _timers();
    notifyListeners();
  }

  void message(String text) {
    alert = text;
    update();
  }

  Future<void> init({bool headless = false}) async {
    _headless = headless;
    try {
      final raw = await platform.invokeMethod<String>('load');
      if (raw != null && raw.isNotEmpty) data = jsonDecode(raw);
      if (['Vayu/0.1', 'Vayu/0.2', 'Vayu/0.3'].contains(data['agent']))
        data['agent'] = 'Vayu/0.4';
      session = jsonDecode(
        await platform.invokeMethod<String>('session') ?? 'null',
      );
      if (host.systemProxy)
        stale = await platform.invokeMethod<bool>('stale') ?? false;
      await refreshNetwork();
      ranking.restore(data['quality'] ?? {});
      if (!headless) {
        _visible =
            WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused;
        _lifecycle ??= AppLifecycleListener(onStateChange: _onState);
        if (host == AppHost.macOS || mobile) {
          platform.setMethodCallHandler((call) async {
            if (call.method == 'quick') {
              await takeShortcut();
            } else if (call.method == 'sleep') {
              _sleepingSession = session;
            } else if (call.method == 'wake' ||
                call.method == 'networkChanged') {
              await networkChanged(call.method == 'wake');
            } else if (call.method == 'refreshDue') {
              await checkAuto(background: true);
            } else if (call.method == 'cancelRefresh') {
              await cancelMaintenance();
            }
          });
        }
      }
    } catch (_) {
      locked = true;
    }
    loaded = true;
    update();
    if (!locked && !headless) {
      if (host == AppHost.macOS) await login();
      await ensureDefault();
      if (mobile) {
        WidgetsBinding.instance.addPostFrameCallback((_) => takeShortcut());
        WidgetsBinding.instance.scheduleFrame();
      }
      menuStatus();
      if (host != AppHost.ios && !disposed) {
        _updateTimer = Timer.periodic(
          const Duration(hours: 1),
          (_) => checkVersion(),
        );
        unawaited(checkVersion());
      }
      unawaited(_schedule());
      if (_visible) unawaited(checkAuto());
    }
  }

  Future<void> commit(Json delta) async {
    if (locked) throw Problem('vault');
    final before = data;
    final changed = {...data, ...delta};
    data = changed;
    try {
      await platform.invokeMethod('save', jsonEncode(changed));
    } catch (_) {
      if (identical(data, changed)) data = before;
      throw Problem('vault');
    }
    if (delta.containsKey('groups') || delta.containsKey('minutes')) {
      _feedTimer?.cancel();
      _feedTimer = null;
      if (_lifecycle != null) unawaited(_schedule());
    }
    update();
  }

  Future<void> option(Json delta) async {
    if (working || active && delta.containsKey('directIran')) return;
    try {
      if (delta.keys.any(const {'agent', 'minutes', 'ready'}.contains)) {
        await cancelMaintenance();
      }
      await commit(delta);
      if (_visible &&
          !delta.containsKey('healthConsent') &&
          (delta.containsKey('minutes') || delta.containsKey('ready'))) {
        unawaited(checkAuto());
      }
    } catch (e) {
      message(err(e));
    }
  }

  Future<void> action(String key, Future<void> Function() task) async {
    if (working || locked) return;
    busy = key;
    cancel = false;
    completed = 0;
    all = 0;
    update();
    try {
      if (_maintenance != null) await cancelMaintenance();
      await task();
    } catch (e) {
      message(err(e));
    } finally {
      busy = null;
      update();
    }
  }

  Future<void> importText(
    String text, {
    String name = '',
    String? authorization,
    Json? replace,
    bool silent = false,
  }) async {
    text = text.trim();
    if (text.startsWith('http://')) throw Problem('https');
    final sub = text.startsWith('https://');
    final url = sub ? text : '';
    var info = '';
    FeedResponse? downloaded;
    if (sub) {
      final match = groups.where((g) => g['url'] == url).firstOrNull;
      if (replace != null && match != null && replace['id'] != match['id'])
        throw Problem('duplicate');
      replace ??= match;
      if (authorization != null && authorization.contains(RegExp(r'[\r\n]')))
        throw Problem('format');
      final body = downloaded = await fetchSubscription(
        url,
        data['agent'],
        authorization ?? replace?['authorization'] ?? '',
      );
      info = body.info ?? '';
      text = body.text!;
    }
    final parsed = await parseNodes(text);
    final existing = nodes.map(nodeId).toSet();
    final saved = sub
        ? parsed.nodes
        : parsed.nodes.where((o) => !existing.contains(nodeId(o))).toList();
    if (saved.isEmpty) throw Problem('duplicate');
    final id = replace?['id'] ?? hash(sub ? url : now.toString());
    final label = name.isNotEmpty
        ? clean(name)
        : replace?['name'] ?? (sub ? Uri.parse(url).host : '');
    final group = {
      'id': id,
      'name': label,
      'url': url,
      if (sub)
        'authorization': authorization ?? replace?['authorization'] ?? '',
      'updated': now,
      'info': info,
      if (downloaded != null) ...{
        'etag': downloaded.etag,
        'modified': downloaded.modified,
        'digest': hash(text),
      },
      'skipped': parsed.rejected,
      'nodes': saved,
    };
    final next = [
      for (final g in groups)
        if (g['id'] != id) g,
      group,
    ];
    final old = current;
    String selected = data['selected'] ?? '';
    if (replace == null && !active) selected = nodeId(saved.first);
    if (!next.any(
      (g) => (g['nodes'] as List).any((o) => nodeId(o) == selected),
    )) {
      selected = nodeId(
        saved.where((o) => old != null && title(old) == title(o)).firstOrNull ??
            saved.first,
      );
    }
    await commit({
      'groups': next,
      'selected': selected,
      if (replace == null && !active) 'automatic': false,
    });
    if (!silent) {
      var msg = t(
        '${saved.length} سرور ذخیره شد',
        'Saved ${saved.length} server(s)',
      );
      if (parsed.rejected > 0)
        msg += t(
          ' • ${parsed.rejected} مورد ناسازگار',
          ' • ${parsed.rejected} unsupported',
        );
      message(msg);
    }
  }

  Future<void> remove({Json? node, Json? group}) async {
    if (active) throw Problem('disconnect');
    final next = <Json>[];
    for (final g in groups) {
      if (g['id'] == group?['id']) continue;
      final remaining = [
        for (final Json n in g['nodes'])
          if (node == null || nodeId(n) != nodeId(node)) n,
      ];
      if (remaining.isNotEmpty || (g['nodes'] as List).isEmpty)
        next.add({...g, 'nodes': remaining});
    }
    final ids = {
      for (final g in next)
        for (final n in g['nodes']) nodeId(n),
    };
    await commit({
      'groups': next,
      'favorites': (data['favorites'] as List).where(ids.contains).toList(),
      'selected': ids.contains(data['selected'])
          ? data['selected']
          : ids.firstOrNull,
    });
  }

  Future<void> star(Json o) async {
    final favs = List.of(data['favorites']);
    if (!favs.remove(nodeId(o))) favs.add(nodeId(o));
    await option({'favorites': favs});
  }

  void report(Json o, int ms) {
    ranking.record(o, ms);
    completed++;
    if (ms >= 0) passed++;
    update();
  }

  Future<void> saveQuality() => commit({'quality': ranking.snapshot(nodes)});
  Future<void> test(
    List<Json> list, {
    bool fastest = false,
    Json? selection,
  }) async {
    if (active) throw Problem('disconnect');
    if (stale) throw Problem('proxy');
    if (fastest && tun && !mobile)
      await platform.invokeMethod<void>('tunPreflight');
    final pool = list
        .where((o) => publicCandidate(o) && (!fastest || encrypted(o)))
        .toList();
    if (pool.isEmpty) {
      message(t('سرور عمومی سازگار پیدا نشد.', 'No eligible public servers.'));
      return;
    }
    if (_lifecycle != null) await refreshNetwork();
    final order = ranking.plan(pool, ranking.winner(data));
    final sweep = Completer<void>();
    _sweep = sweep;
    final check = _checks = newCheck();
    completed = passed = 0;
    all = order.length;
    final clock = Stopwatch()..start();
    update();
    try {
      if (fastest) {
        await _quick(order, check, clock, selection ?? {});
      } else {
        // Twelve candidates in the core at once, with at most six
        // live requests. Refill a slot as soon as its result arrives.
        for (int i = 0; i < order.length && !cancel; i += 12) {
          final block = order.skip(i).take(12).toList();
          await check.batch(block, quick: false, result: report);
          if (completed > 0 && i % 60 == 48) await saveQuality();
        }
        if (!cancel && passed > 0 && order.length > 1) {
          final leaders =
              order.where((n) => ranking.of(n)?.good == true).toList()
                ..sort((a, b) => ranking.compare(a, b));
          rechecking = true;
          update();
          try {
            final results = <String, int>{};
            final top = leaders.take(6).toList();
            if (top.isNotEmpty)
              await check.batch(
                top,
                quick: false,
                host: targets[1],
                result: (o, ms) => results[nodeId(o)] = ms,
              );
            // A single blocked test destination must not demote the whole group.
            if (!cancel && results.values.any((ms) => ms >= 0)) {
              for (final node in top) {
                final ms = results[nodeId(node)];
                if (ms != null) ranking.record(node, ms);
              }
            }
          } finally {
            rechecking = false;
            update();
          }
        }
        if (!cancel)
          message(
            t(
              '$passed از $completed سرور پاسخ معتبر دادند.',
              '$passed of $completed servers passed.',
            ),
          );
      }
    } finally {
      try {
        if (completed > 0) await saveQuality();
      } finally {
        _checks = null;
        _sweep = null;
        // The enclosing action resets busy before a waiting tap resumes.
        scheduleMicrotask(() => sweep.complete());
      }
    }
  }

  Future<void> _quick(
    List<Json> order,
    HealthCheck check,
    Stopwatch clock,
    Json selection,
  ) async {
    final eligible = List<Json>.of(order);
    var attempts = 0;
    bool mayTry() =>
        !cancel && attempts < 3 && clock.elapsedMilliseconds < 20000;

    Future<bool> activate(Json n) async {
      attempts++;
      await commit({'selected': nodeId(n)});
      if (cancel) return false;
      try {
        final backups = failover ? ranking.alternatives(n, eligible) : <Json>[];
        await connect(checked: true, smart: true, backups: backups);
      } on Problem catch (e) {
        if (e.key != 'core' || active) rethrow;
        ranking.record(n, -1);
        return false;
      }
      if (!verified) {
        if (active) await stop();
        return false;
      }
      await commit({
        (ranking.network == 'default' ? 'winner' : 'winner.' + ranking.network):
            nodeId(n),
        'automatic': true,
        'scope': selection,
      });
      return true;
    }

    // Try one recent success without another six-way race. Always verify
    // the live route. On failure race the remaining candidates normally.
    final ready = order.where((n) => ranking.of(n)?.good == true).firstOrNull;
    if (ready != null && mayTry()) {
      if (failover && ranking.alternatives(ready, eligible).isEmpty) {
        final picks = eligible
            .where((o) => ranking.of(o)?.fresh != true)
            .take(3)
            .toList();
        if (picks.isNotEmpty) {
          await check.batch(picks, quick: true, result: report);
          order.removeWhere(picks.contains);
          if (!mayTry()) return;
        }
      }
      order.remove(ready);
      completed++;
      if (await activate(ready)) {
        passed++;
        return;
      }
      if (failover) {
        for (final n in ranking.alternatives(ready, eligible)) {
          if (!mayTry()) return;
          order.remove(n);
          if (await activate(n)) return;
        }
      }
    }
    for (int i = 0; i < order.length && mayTry(); i += 6) {
      if (clock.elapsedMilliseconds >= 18000) break;
      final best = <Json>[];
      await check.batch(
        order.skip(i).take(6).toList(),
        quick: true,
        host: i % 12 == 0 ? targets[0] : targets[1],
        result: (node, ms) {
          report(node, ms);
          if (ms >= 0) best.add(node);
        },
      );
      best.sort((a, b) => ranking.compare(a, b));
      for (final n in best) {
        if (!mayTry()) break;
        if (await activate(n)) return;
      }
    }
    if (!cancel)
      message(
        t(
          'اتصال مطمئن پیدا نشد. پینگ همه را امتحان کن.',
          'No verified route yet. Try testing all servers.',
        ),
      );
  }

  Future<void> connect({
    bool checked = false,
    bool smart = false,
    List<Json> backups = const [],
  }) async {
    if (stale) throw Problem('proxy');
    if (active || current == null) return;
    final node = current!;
    final ports =
        ((await invoke('getFreePorts', {
                  'count': 3,
                  'excludePorts': [proxyPort],
                }))['ports']
                as List)
            .cast<int>();
    final checks = ports.skip(1).toList();
    final meta = {
      'start': now,
      'port': ports.first,
      'id': nodeId(node),
      'system': system,
      'mode': mode,
      'directIran': directIran,
      'checks': checks,
      'smart': smart,
      if (smart && backups.isNotEmpty) 'standbys': backups.map(nodeId).toList(),
    };
    final config = runtimeConfig(
      node,
      ports.first,
      tun,
      directIran: directIran,
    );
    if (smart) configureFailover(config, backups);
    final inbound = config['inbounds'] as List;
    for (int i = 0; i < targets.length; i++) {
      inbound.add(probeInbound('health$i', checks[i], targets[i]));
    }
    if (cancel && smart) return;
    final raw = await platform.invokeMethod<String>(
      'start',
      jsonEncode({
        'config': config,
        'mode': mode,
        'system': system,
        'resolver': host == AppHost.macOS && tun ? macDns : data['dns'],
        if (host.exclusions && tun && data['onlyApps'] == true)
          'included': data['included'] ?? [],
        'excluded': host.exclusions && tun && data['onlyApps'] != true
            ? (data['excluded'] ?? [])
            : [],
        'session': meta,
      }),
    );
    if (jsonDecode(raw!)['success'] != true) throw Problem('core');
    _sleepingSession = null;
    session = meta;
    menuStatus();
    rx = tx = 0;
    down = up = null;
    lastCheck = now;
    _idleSamples = 0;
    update();
    if (cancel && smart) {
      await stop();
      return;
    }
    if (checked) await checkRoute();
  }

  Future<void> checkRoute({bool silent = false}) async {
    final token = session;
    if (token == null || token['checks'] == null || verifying) return;
    verifying = true;
    update();
    final check = newCheck();
    try {
      final ms = await check.verify((token['checks'] as List).cast<int>());
      if (session != token) return;
      if ((mobile || tun || host.worker) &&
          await platform.invokeMethod<String>('session') == null) {
        session = null;
        menuStatus();
        cancel = true;
        if (!mobile) message(err(Problem(host.worker ? 'core' : 'network')));
        return;
      }
      token['checked'] = ms < 0 ? 0 : now;
      token['ms'] = ms;
      final route = routedNode;
      if (route != null) ranking.record(route, ms);
      if (busy != 'smart') {
        await saveQuality();
        if (silent) return;
        message(
          ms < 0
              ? t(
                  'مسیر پاسخ نداد. یک سرور دیگر را امتحان کن.',
                  'No verified response. Try a different server.',
                )
              : t('پاسخ معتبر در $ms میلی‌ثانیه', 'Verified in $ms ms'),
        );
      }
    } finally {
      check.cancel();
      verifying = false;
      update();
    }
  }

  Future<void> stop() async {
    _sleepingSession = null;
    _networkDebounce?.cancel();
    final raw = await platform.invokeMethod<String>(
      'stop',
      envelope('stopXray'),
    );
    if (jsonDecode(raw!)['success'] != true) throw Problem('core');
    session = null;
    menuStatus();
    down = up = null;
    if (_speedDirty) {
      _speedDirty = false;
      await saveQuality();
    }
    update();
    if (data['seedV2'] != true && _lifecycle != null) {
      Timer.run(ensureDefault);
    }
  }

  // Only the clock and live numbers repaint on an otherwise idle dashboard.
  final seconds = ValueNotifier<int>(0);
  final counters = ValueNotifier<int>(0);
  int _idleSamples = 0;
  int lastCheck = 0;
  Future<void> tick() async {
    if (fetching || !active || !_visible && host != AppHost.macOS) return;
    fetching = true;
    final token = session;
    final previous = (rx, tx, up, down);
    try {
      if ((mobile || tun || host.worker) &&
          await platform.invokeMethod<String>('session') == null) {
        if (session == token) {
          session = null;
          menuStatus();
          if (!mobile) message(err(Problem(host.worker ? 'core' : 'network')));
          down = up = null;
        }
        return;
      }
      if (token != session || !_visible && host != AppHost.macOS) return;
      if (_idleSamples >= 4 && now - lastCheck < 3800) return;
      final v = await totals(
        token!['port'],
        observed: (statuses) {
          if (token == session) applyObservation(statuses);
        },
      ).timeout(const Duration(seconds: 3));
      if (token != session) return;
      _idleSamples = rx == v[0] && tx == v[1] ? _idleSamples + 1 : 0;
      final dt = max(1, now - lastCheck);
      down = rx == null
          ? null
          : ((v[0] - rx!) * 1000 / dt).round().clamp(0, 1 << 52);
      up = tx == null
          ? null
          : ((v[1] - tx!) * 1000 / dt).round().clamp(0, 1 << 52);
      if (dt >= 750 &&
          dt <= 5000 &&
          (down ?? 0) >= 32768 &&
          !directIran &&
          !unreachable) {
        final route = routedNode;
        if (route != null) {
          ranking.of(route)?.observe(down!);
          _speedDirty = true;
        }
      }
      menuStatus();
      lastCheck = now;
      rx = v[0];
      tx = v[1];
    } catch (_) {
      down = up = null;
    } finally {
      fetching = false;
      if (!disposed && _visible) {
        if (token != session) {
          update();
        } else {
          seconds.value++;
          if (previous != (rx, tx, up, down)) counters.value++;
          final checked = token?['checked'] as int? ?? 0;
          if (checked > 0 && !verified) {
            token!['checked'] = 0;
            update();
          }
        }
      }
    }
  }

  @override
  void dispose() {
    disposed = true;
    cancel = true;
    _checks?.cancel();
    _statsTimer?.cancel();
    _feedTimer?.cancel();
    _ageTimer?.cancel();
    seconds.dispose();
    counters.dispose();
    _lifecycle?.dispose();
    _networkDebounce?.cancel();
    _updateTimer?.cancel();
    releases.cancel();
    if ((mobile || host == AppHost.macOS) && _lifecycle != null) {
      platform.setMethodCallHandler(null);
    }
    unawaited(cancelMaintenance());
    super.dispose();
  }
}
