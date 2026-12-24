part of '../main.dart';

extension Subscriptions on _Shell {
  Widget subscriptions() {
    final subs = s.groups
        .where((g) => g['url'] != '' || g['name'] != '')
        .toList();
    if (subs.isEmpty) return empty(true);
    return ListView(
      children: [
        heading(
          t('اشتراک‌ها', 'Subscriptions'),
          subs.length,
          buttons: [
            actionIcon(
              L.refreshCw,
              t('به‌روزرسانی همه', 'Refresh all'),
              s.working
                  ? null
                  : () => refresh(subs.where((g) => g['url'] != '').toList()),
            ),
          ],
        ),
        largeGap,
        for (final g in subs)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: box(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(L.layers, color: blue),
                      gap,
                      Expanded(child: txt(g['name'], 17, ink, FontWeight.w700)),
                      if (g['url'] != '')
                        actionIcon(
                          L.pencil,
                          t('ویرایش اشتراک', 'Edit subscription'),
                          () => openImport(sub: true, replace: g),
                        ),
                      if (g['url'] != '')
                        actionIcon(
                          L.refreshCw,
                          t('به‌روزرسانی', 'Refresh'),
                          s.working ? null : () => refresh([g]),
                        ),
                      actionIcon(L.trash2, t('حذف', 'Delete'), () async {
                        if (await confirm(
                          t('حذف اشتراک', 'Delete subscription'),
                          t(
                            'تمام سرورهای این اشتراک حذف می‌شوند.',
                            'All servers in this subscription will be removed.',
                          ),
                          t('حذف', 'Delete'),
                        ))
                          await s.action('delete', () => s.remove(group: g));
                      }),
                    ],
                  ),
                  txt(
                    g['updated'] == 0
                        ? t('در انتظار دریافت', 'Pending download')
                        : t('آخرین بررسی موفق  •  ', 'Last checked  •  ') +
                              stamp(g['checked'] ?? g['updated']),
                    12,
                    pale,
                  ),
                  if ((g['failures'] ?? 0) > 0 && s.interval > 0)
                    txt(
                      t(
                        'بررسی ناموفق بود. تلاش دوباره در پس‌زمینه.',
                        'Check failed. Retrying in the background.',
                      ),
                      12,
                      peach,
                    ),
                  if ((g['skipped'] ?? 0) > 0)
                    txt(
                      t(
                        '${g["skipped"]} ورودی ناسازگار',
                        '${g["skipped"]} unsupported entries',
                      ),
                      12,
                      pale,
                    ),
                  quota(g['info']),
                  gap,
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if ((g['nodes'] as List).isNotEmpty)
                        TextButton.icon(
                          icon: const Icon(L.activity, size: 17),
                          label: Text(t('پینگ اشتراک', 'Test feed')),
                          onPressed: s.working || s.active
                              ? null
                              : () {
                                  reset();
                                  source = g['id'];
                                  go(1);
                                  runTest((g['nodes'] as List).cast<Json>());
                                },
                        ),
                      TextButton.icon(
                        onPressed: () {
                          reset();
                          source = g['id'];
                          go(1);
                        },
                        icon: const Icon(L.server, size: 17),
                        label: Text(
                          g['nodes'].length.toString() + t(' سرور', ' servers'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        primary(
          t('افزودن اشتراک', 'Add subscription'),
          L.plus,
          () => openImport(sub: true),
          soft: true,
        ),
      ],
    );
  }

  String stamp(int ms) => DateTime.fromMillisecondsSinceEpoch(
    ms,
  ).toLocal().toString().substring(0, 16);
  Widget quota(String info) {
    final fields = {
      for (final m in RegExp(r'(\w+)\s*=\s*(\d+)').allMatches(info))
        m[1]!: int.tryParse(m[2]!) ?? 0,
    };
    final used = (fields['upload'] ?? 0) + (fields['download'] ?? 0);
    final total = fields['total'] ?? 0, expires = fields['expire'] ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (total > 0) ...[
          largeGap,
          LinearProgressIndicator(
            value: (used / total).clamp(0, 1),
            minHeight: 6,
            borderRadius: BorderRadius.circular(6),
            color: mint,
          ),
          gap,
          txt(t('مصرف  ', 'Used  ') + bytes(used) + ' / ' + bytes(total), 13),
        ],
        if (expires > 0 && expires < 8640000000000) ...[
          gap,
          txt(t('انقضا  ', 'Expires  ') + stamp(expires * 1000), 13),
        ],
      ],
    );
  }

  Future<void> refresh(List<Json> groups) => s.action('refresh', () async {
    if (s.active) throw Problem('disconnect');
    int errors = 0;
    for (final g in groups) {
      try {
        await s.importText(g['url'], replace: g, silent: true);
      } catch (_) {
        errors++;
      }
    }
    s.message(
      errors > 0
          ? t(
              'به‌روزرسانی $errors اشتراک ناموفق بود. فهرست قبلی حفظ شد.',
              'Failed to refresh $errors feed(s). Previous profiles kept.',
            )
          : t('اشتراک‌ها به‌روز شدند', 'Subscriptions updated'),
    );
  });
}
