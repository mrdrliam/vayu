part of '../main.dart';

extension ServerList on _Shell {
  Widget heading(String text, int count, {List<Widget> buttons = const []}) =>
      Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(child: txt(text, 22, ink, FontWeight.w800)),
                gap,
                if (count > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    decoration: box(edge, 20),
                    child: txt('$count', 12, pale, FontWeight.w700),
                  ),
              ],
            ),
          ),
          gap,
          ...buttons,
        ],
      );
  Widget servers() {
    final list = s.nodes;
    final chosenGroup = source == ''
        ? null
        : s.groups.where((g) => g['id'] == source).firstOrNull;
    final allowed = chosenGroup == null
        ? null
        : {for (final Json n in chosenGroup['nodes']) nodeId(n)};
    final visible = list.where((o) {
      if (filter == 1 && !s.favorite(o)) return false;
      if (allowed != null && !allowed.contains(nodeId(o))) return false;
      if (query.isEmpty) return true;
      return (title(o) + address(o) + s.subtitle(o)).toLowerCase().contains(
        query.toLowerCase(),
      );
    }).toList();
    if (s.ranking.history.isNotEmpty) {
      final original = {for (final (i, n) in visible.indexed) nodeId(n): i};
      visible.sort((a, b) {
        final qa = s.ranking.of(a), qb = s.ranking.of(b);
        if (qa?.delay == null && qb?.delay == null)
          return original[nodeId(a)]!.compareTo(original[nodeId(b)]!);
        return s.ranking.compare(a, b, latency: filter == 2);
      });
    }
    final healthy = visible.where((n) => s.ranking.of(n)?.good == true).length;
    final testing = s.busy == 'test' || s.busy == 'smart';
    if (list.isEmpty && s.defaultPending)
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (s.working)
              const CircularProgressIndicator()
            else
              const Icon(L.cloudOff, color: peach, size: 36),
            largeGap,
            txt(feedName, 19, ink, FontWeight.w700),
            gap,
            Text(
              s.working
                  ? t('دریافت سرورهای اشتراک…', 'Loading subscription…')
                  : t('دریافت اشتراک انجام نشد.', 'Subscription unavailable.'),
              style: style(14, pale),
            ),
            if (!s.working) ...[
              largeGap,
              primary(t('تلاش دوباره', 'Retry'), L.refreshCw, s.retryDefault),
            ],
          ],
        ),
      );
    if (list.isEmpty) return empty(false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading(
          chosenGroup?['name'] ?? t('سرورها', 'Servers'),
          allowed?.length ?? list.length,
          buttons: [
            if (testing)
              TextButton(
                onPressed: s.cancel || s.active ? null : s.cancelTests,
                child: Text(
                  s.cancel ? t('توقف…', 'Stopping…') : t('توقف', 'Stop'),
                ),
              )
            else if (healthy > 0)
              Row(
                children: [
                  const Icon(L.circleCheck, color: mint, size: 16),
                  const SizedBox(width: 5),
                  txt(
                    t('$healthy سالم', '$healthy ready'),
                    13,
                    mint,
                    FontWeight.w700,
                  ),
                ],
              ),
          ],
        ),
        gap,
        if (testing)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: box(card, 15),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: txt(
                        s.verifying
                            ? t('بررسی مسیر', 'Checking route')
                            : s.rechecking
                            ? t('تأیید برترین‌ها', 'Verifying top picks')
                            : s.busy == 'smart'
                            ? t('جستجوی سریع', 'Quick search')
                            : t('پینگ سرورها', 'Testing servers'),
                        13,
                        ink,
                        FontWeight.w700,
                      ),
                    ),
                    txt(t('${s.passed} موفق', '${s.passed} passed'), 12, mint),
                    gap,
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: txt('${s.completed} / ${s.all}', 12, pale),
                    ),
                  ],
                ),
                gap,
                LinearProgressIndicator(
                  value:
                      s.rechecking ||
                          s.verifying ||
                          s.busy == 'smart' ||
                          s.all == 0
                      ? null
                      : s.completed / s.all,
                  minHeight: 4,
                  color: mint,
                  backgroundColor: edge,
                  borderRadius: BorderRadius.circular(4),
                ),
                if (s.busy == 'test' && healthy > 0)
                  TextButton.icon(
                    onPressed: () => useBest(visible),
                    icon: const Icon(L.zap, size: 16),
                    label: Text(
                      t(
                        'اتصال به بهترین نتیجه تا اینجا',
                        'Use best result now',
                      ),
                    ),
                  ),
              ],
            ),
          )
        else if (s.active)
          primary(
            s.verifying
                ? t('در حال بررسی…', 'Checking…')
                : t('تست اتصال فعلی', 'Check current route'),
            L.activity,
            s.working ? null : checkActive,
            soft: true,
          )
        else
          Row(
            children: [
              Expanded(
                child: primary(
                  t('پینگ همه', 'Ping all'),
                  L.activity,
                  s.working || visible.isEmpty ? null : () => runTest(visible),
                  soft: true,
                ),
              ),
              gap,
              Expanded(
                flex: 1,
                child: primary(
                  t('اتصال هوشمند', 'Smart connect'),
                  L.zap,
                  s.working || visible.isEmpty
                      ? null
                      : () => runTest(visible, fastest: true),
                ),
              ),
            ],
          ),
        gap,
        TextField(
          controller: search,
          onChanged: (v) => change(() => query = v),
          decoration: InputDecoration(
            prefixIcon: const Icon(L.search, size: 19, color: pale),
            hintText: t(
              'جستجوی نام، آدرس یا پروتکل',
              'Search by name, address or protocol',
            ),
            suffixIcon: query.isEmpty
                ? null
                : actionIcon(L.x, t('پاک کردن', 'Clear'), () {
                    change(() {
                      query = '';
                      search.clear();
                    });
                  }),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final (i, label) in [
              t('همه', 'All'),
              t('پسندیده', 'Starred'),
              t('تأخیر', 'Latency'),
            ].indexed)
              Flexible(
                child: TextButton(
                  onPressed: () => change(() {
                    filter = i;
                    if (i != 2) source = '';
                  }),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                  ),
                  child: txt(
                    label,
                    13,
                    filter == i && source.isEmpty ? peach : pale,
                    FontWeight.w700,
                  ),
                ),
              ),
            const Spacer(),
            if (source.isNotEmpty)
              actionIcon(
                L.x,
                t('لغو فیلتر', 'Reset filter'),
                () => change(reset),
              ),
            txt(
              t('${visible.length} مورد', '${visible.length} total'),
              12,
              pale,
            ),
          ],
        ),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: txt(
                    t('موردی پیدا نشد', 'No matching profiles'),
                    14,
                    pale,
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 16),
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => gap,
                  itemBuilder: (_, i) => server(visible[i]),
                ),
        ),
      ],
    );
  }

  Widget server(Json o) {
    final selected =
        (!s.automatic || s.active) && nodeId(o) == nodeId(s.routedNode!);
    final ping = s.ranking.of(o)?.delay;
    final chosen = selected ? peach : edge;
    final label = title(
      o,
    ).replaceAll(RegExp(r'[\u{1F1E6}-\u{1F1FF}]{2}', unicode: true), '').trim();
    return Material(
      key: ValueKey(nodeId(o)),
      color: selected ? const Color(0xff262438) : card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: BorderSide(color: chosen.withValues(alpha: .76)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(17),
        onTap: () async {
          if (s.discovering && !s.active) await s.cancelTests();
          if (s.working || !mounted) return;
          if (s.active && !selected) {
            toast(s.err(Problem('disconnect')));
            return;
          }
          await s.option({'selected': nodeId(o), 'automatic': false});
          if (mounted && !wide) go(0);
        },
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 13, 3, 13),
          child: Row(
            children: [
              badge(o),
              gap,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (s.favorite(o))
                          const Padding(
                            padding: EdgeInsetsDirectional.only(end: 5),
                            child: Icon(L.star, size: 17, color: peach),
                          ),
                        Flexible(
                          child: txt(
                            label.isEmpty ? address(o) : label,
                            15,
                            ink,
                            FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: txt(s.subtitle(o), 11, pale),
                    ),
                  ],
                ),
              ),
              if (ping != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: txt(
                    ping < 0 ? t('ناموفق', 'Failed') : '\u2066$ping ms\u2069',
                    12,
                    ping < 0 ? peach : mint,
                  ),
                ),
              if (selected)
                Icon(
                  s.active ? L.circleCheck : L.circleDot,
                  size: 17,
                  color: s.active ? mint : peach,
                ),
              actionIcon(
                L.ellipsisVertical,
                t('گزینه‌های سرور', 'Server options'),
                () => details(o),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget empty(bool sub) {
    final text = sub
        ? t('هنوز اشتراکی نداری', 'No subscriptions yet')
        : t('اولین سرورت را اضافه کن', 'Add your first server');
    return LayoutBuilder(
      builder: (_, c) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: c.maxHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 174,
                    height: 130,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        for (double d in [124, 92, 64])
                          Container(
                            width: d,
                            height: d,
                            decoration: BoxDecoration(
                              color: d == 64
                                  ? const Color(0xff27375f)
                                  : Colors.transparent,
                              shape: BoxShape.circle,
                              border: Border.all(color: d == 64 ? blue : edge),
                            ),
                          ),
                        Icon(sub ? L.layers : L.globe, color: blue, size: 32),
                        for (final p in [
                          (32.0, 33.0, mint),
                          (112.0, 95.0, peach),
                          (138.0, 37.0, blue),
                        ])
                          Positioned(
                            left: p.$1,
                            top: p.$2,
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: p.$3,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  largeGap,
                  Text(
                    text,
                    style: style(21, ink, FontWeight.w800),
                    textAlign: TextAlign.center,
                  ),
                  gap,
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 310),
                    child: Text(
                      sub
                          ? t(
                              'با لینک اشتراک، فهرست سرورها را یک‌جا دریافت و به‌روز کن.',
                              'Import a subscription URL to keep a group of servers up to date.',
                            )
                          : t(
                              'لینک کانفیگ، اشتراک یا تصویر QR را وارد کن.',
                              'Paste a profile or subscription link, or import a QR image.',
                            ),
                      textAlign: TextAlign.center,
                      style: style(14, pale).copyWith(height: 1.75),
                    ),
                  ),
                  const SizedBox(height: 26),
                  primary(
                    sub
                        ? t('افزودن اشتراک', 'Add subscription')
                        : t('افزودن لینک', 'Import link'),
                    L.link2,
                    () => openImport(sub: sub),
                  ),
                  if (!sub) ...[
                    gap,
                    TextButton.icon(
                      onPressed: () => openImport(scan: true),
                      icon: const Icon(L.qrCode, size: 18),
                      label: Text(t('انتخاب تصویر QR', 'Choose QR image')),
                      style: TextButton.styleFrom(foregroundColor: blue),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
