part of '../main.dart';

extension ServerActions on _Shell {
  Future<bool> confirm(String title, String message, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title, style: style(19, ink, FontWeight.w700)),
          content: Text(message, style: style(14, pale)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('انصراف', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
  Future<bool> allowChecks({bool preparing = false}) async {
    if (s.data['healthConsent'] == true &&
        !preparing &&
        (s.data['ready'] != null || s.interval == 0))
      return true;
    final prepare = preparing || s.interval > 0 && s.data['ready'] == null;
    final ok = await confirm(
      t('تست از مسیر سرور', 'Route check'),
      t(
            'برای پینگ، از مسیر سرورها درخواست کوتاه HTTPS به Cloudflare و Google ارسال می‌شود. ارائه‌دهندهٔ سرور آدرس IP تو را می‌بیند. اتصال هوشمند ممکن است تا سه سرور را امتحان کند. در حالت Proxy فقط برنامه‌های تنظیم‌شده از این مسیر استفاده می‌کنند.',
            'Tests send small HTTPS requests to Cloudflare and Google through the servers. Relays see your IP address. Smart connect may try up to three routes. In Proxy mode only configured apps use this route.',
          ) +
          (prepare
              ? t(
                  '\n\nبرای آماده‌سازی، بررسی خودکار تا سه سرور در هر نوبت، از جمله در پس‌زمینهٔ اندروید، فعال می‌شود. از تنظیمات می‌توانی آن را خاموش کنی.',
                  '\n\nThis also enables automatic checks of up to three servers per cycle, including in the background on Android. You can turn them off in Settings.',
                )
              : ''),
      t('ادامه', 'Continue'),
    );
    if (!ok || !mounted) return false;
    await s.option({'healthConsent': true, if (prepare) 'ready': true});
    return mounted && s.data['healthConsent'] == true;
  }

  Future<void> checkActive() async {
    if (await allowChecks()) await s.action('verify', s.checkRoute);
  }

  Future<void> useBest(List<Json> pool) async {
    final good = pool
        .where((n) => s.ranking.of(n)?.good == true && encrypted(n))
        .toList();
    if (good.isEmpty) {
      toast(
        t('هنوز گزینهٔ رمزگذاری‌شده پیدا نشده.', 'No encrypted candidate yet.'),
      );
      return;
    }
    await s.cancelTests();
    if (mounted && !s.active) await runTest(good, fastest: true, base: pool);
  }

  Future<void> connectSelected() async {
    final o = s.current;
    if (o == null || s.working || s.active) return;
    final security = o['streamSettings']?['security'];
    if (!['tls', 'reality'].contains(security) &&
        ['vless', 'trojan', 'http', 'socks'].contains(o['protocol']) &&
        (o['settings']['encryption'] ?? 'none') == 'none') {
      if (!await confirm(
        t('اتصال بدون رمزنگاری', 'Unencrypted transport'),
        t(
          'این کانفیگ رمزنگاری بین برنامه و سرور را فراهم نمی‌کند. داده‌های بدون HTTPS ممکن است قابل مشاهده باشند.',
          'This profile does not encrypt the transport to the server. Non-HTTPS traffic may be visible.',
        ),
        t('ادامه', 'Continue'),
      ))
        return;
    }
    await s.action(
      'connect',
      () => s.connect(checked: s.data['healthConsent'] == true),
    );
  }

  Future<void> runTest(
    List<Json> nodes, {
    bool fastest = false,
    List<Json>? base,
    bool home = false,
  }) async {
    if (home && nodes.isEmpty) {
      reset();
      go(1);
      toast(
        t(
          'انتخاب قبلی خالی است. دوباره سرور انتخاب کن.',
          'Your last selection is empty. Choose servers again.',
        ),
      );
      return;
    }
    final selection = home
        ? s.scope
        : <String, dynamic>{
            if (source.isNotEmpty) 'group': source,
            if (filter == 1) 'stars': true,
            if (query.isNotEmpty) 'ids': (base ?? nodes).map(nodeId).toList(),
          };
    if (s.active) {
      toast(s.err(Problem('disconnect')));
      return;
    }
    if (!await allowChecks()) return;
    if (fastest && !wide) go(0);
    await s.action(
      fastest ? 'smart' : 'test',
      () => s.test(nodes, fastest: fastest, selection: selection),
    );
    if (mounted && s.active && !wide) go(0);
  }

  Future<void> details(Json o) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: card,
        title: Text(title(o), maxLines: 2, overflow: TextOverflow.ellipsis),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(
              address(o) +
                  (o['protocol'] == 'wireguard'
                      ? ''
                      : ':' + o['settings']['port'].toString()) +
                  '\n' +
                  transport(o),
              textDirection: TextDirection.ltr,
              style: style(13, pale),
            ),
          ),
          for (final i in [
            (
              'star',
              L.star,
              s.favorite(o)
                  ? t('حذف از پسندیده‌ها', 'Unstar')
                  : t('افزودن به پسندیده‌ها', 'Star server'),
            ),
            ('test', L.activity, t('سنجش تأخیر', 'Test latency')),
            ('share', L.qrCode, t('نمایش لینک و QR', 'Show link and QR')),
            ('delete', L.trash2, t('حذف سرور', 'Delete server')),
          ])
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: Icon(
                i.$2,
                size: 21,
                color: i.$1 == 'delete' ? peach : blue,
              ),
              title: Text(i.$3),
              onTap: () => Navigator.pop(ctx, i.$1),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'star') await s.star(o);
    if (choice == 'test') await runTest([o]);
    if (choice == 'delete' &&
        await confirm(
          t('حذف سرور', 'Delete server'),
          t(
            'ممکن است با به‌روزرسانی اشتراک برگردد.',
            'The server may return after a subscription refresh.',
          ),
          t('حذف', 'Delete'),
        ))
      await s.action('delete', () => s.remove(node: o));
    if (choice == 'share') {
      try {
        final result = ['wireguard', 'http'].contains(o['protocol'])
            ? {
                'links': jsonEncode({
                  'outbounds': [o],
                }),
              }
            : await invoke('convertXrayJsonToShareLinks', {
                'xrayJson': jsonEncode({
                  'outbounds': [o],
                }),
              });
        final link = result['links'].toString().trim();
        if (s.host == AppHost.android)
          await platform.invokeMethod('private', 'on');
        if (!mounted) return;
        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(t('لینک خصوصی سرور', 'Private server link')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (utf8.encode(link).length < 2500)
                    Container(
                      color: Colors.white,
                      padding: const EdgeInsets.all(10),
                      child: QrImageView(
                        data: link,
                        size: 218,
                        backgroundColor: Colors.white,
                      ),
                    ),
                  gap,
                  Text(
                    t(
                      'این لینک اطلاعات ورود دارد. فقط برای فرد مورد اعتماد بفرست.',
                      'This contains credentials. Share it only with someone you trust.',
                    ),
                    style: style(13, pale),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(t('بستن', 'Close')),
              ),
              primary(t('کپی لینک', 'Copy link'), L.copy, () {
                Clipboard.setData(ClipboardData(text: link));
                Navigator.pop(ctx);
                toast(t('کپی شد', 'Copied'));
              }),
            ],
          ),
        );
      } catch (e) {
        if (mounted) toast(s.err(e));
      } finally {
        if (s.host == AppHost.android)
          await platform.invokeMethod('private', 'off');
      }
    }
  }

  Future<void> openImport({
    bool sub = false,
    bool scan = false,
    Json? replace,
  }) async {
    if (s.working) return;
    if (s.active) {
      toast(s.err(Problem('disconnect')));
      return;
    }
    if (s.host == AppHost.android) await platform.invokeMethod('private', 'on');
    if (!mounted) return;
    try {
      final added = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => Importer(s, sub, scan, replace),
      );
      if (added == true && mounted) {
        reset();
        go(
          sub
              ? 2
              : wide
              ? 1
              : 0,
        );
      }
    } finally {
      if (s.host == AppHost.android)
        await platform.invokeMethod('private', 'off');
    }
  }
}
