part of '../main.dart';

extension ConnectionModes on _Shell {
  Future<void> selectApps() async {
    try {
      final apps = await platform.invokeListMethod('apps') ?? [];
      var only = s.data['onlyApps'] == true;
      final sets = {
        for (final key in ['excluded', 'included'])
          key: Set<String>.from(s.data[key] ?? []),
      };
      var search = '';
      if (!mounted) return;
      final saved = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, refresh) {
            final excluded = sets[only ? 'included' : 'excluded']!;
            final matches = apps
                .where(
                  (a) =>
                      (a['name'] + ' ' + a['id']).toLowerCase().contains(search)
                          as bool,
                )
                .toList();
            return Dialog(
              insetPadding: const EdgeInsets.all(14),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: [
                    Text(
                      t('مسیریابی برنامه‌ها', 'App routing'),
                      style: style(19, ink, FontWeight.w700),
                    ),
                    SwitchListTile(
                      value: only,
                      onChanged: (v) => refresh(() => only = v),
                      title: Text(
                        t('فقط برنامه‌های انتخابی', 'Only selected apps'),
                        style: style(14),
                      ),
                    ),
                    Text(
                      only
                          ? t(
                              'فقط برنامه‌های انتخاب‌شده از VPN استفاده می‌کنند. حداقل یکی را انتخاب کن.',
                              'Only selected apps use the VPN. Choose at least one app.',
                            )
                          : t(
                              'برنامه‌های انتخاب‌شده مستقیماً از اینترنت استفاده می‌کنند.',
                              'Selected apps will use the network directly.',
                            ),
                      style: style(13, pale),
                    ),
                    gap,
                    TextField(
                      onChanged: (q) => refresh(() => search = q.toLowerCase()),
                      decoration: InputDecoration(
                        hintText: t('جستجوی برنامه', 'Search apps'),
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        itemCount: matches.length,
                        itemBuilder: (_, i) {
                          final a = matches[i];
                          return CheckboxListTile(
                            value: excluded.contains(a['id']),
                            onChanged: (v) => refresh(() {
                              if (v == true) {
                                excluded.add(a['id']);
                              } else {
                                excluded.remove(a['id']);
                              }
                            }),
                            title: txt(a['name']),
                            subtitle: txt(a['id'], 11, pale),
                          );
                        },
                      ),
                    ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: Text(t('انصراف', 'Cancel')),
                        ),
                        const Spacer(),
                        primary(t('ذخیره', 'Save'), L.check, () {
                          if (only &&
                              !apps.any((a) => excluded.contains(a['id'])))
                            return;
                          Navigator.pop(ctx, true);
                        }),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
      if (saved == true)
        await s.option({
          'onlyApps': only,
          for (final item in sets.entries) item.key: item.value.toList(),
        });
    } catch (e) {
      if (mounted) toast(s.err(e));
    }
  }

  Future<void> chooseMode(String next) async {
    if (s.working || s.active || s.stale || s.mode == next) return;
    if (next == 'tun' && s.host.worker) {
      final agreed = await confirm(
        t('تونل شبکه', 'Network tunnel'),
        t(
          'ترافیک IPv4 و IPv6 از تونل عبور خواهد کرد. برای ایجاد رابط شبکه مجوز سیستم لازم است. مسیرهای محلی و DNS ممکن است خارج از تونل باشند.',
          'TUN needs permission to create a network adapter. It routes IPv4 and IPv6 traffic. Local routes and DNS may bypass the tunnel.',
        ),
        t('انتخاب TUN', 'Select TUN'),
      );
      if (!mounted || !agreed) return;
    }
    if (next == 'tun' && s.host == AppHost.macOS) {
      final allow = await confirm(
        t('تونل شبکهٔ مک', 'Mac network tunnel'),
        t(
          'مک برای هدایت ترافیک IPv4 و IPv6 اجازهٔ مدیر می‌خواهد. DNS تونل در حالت خودکار از Cloudflare و در صورت خطا از Google استفاده می‌کند. می‌توانی آن را در تنظیمات تغییر بدهی. مسیرهای محلی و DNS سیستم ممکن است بیرون تونل بمانند. قبل از تغییر شبکه قطع کن.',
          'macOS requests admin approval to route IPv4 and IPv6. Automatic tunnel DNS uses Cloudflare with Google as fallback. You can change it in Settings. Local routes and system DNS may bypass TUN. Disconnect before switching networks.',
        ),
        t('انتخاب TUN', 'Select TUN'),
      );
      if (!mounted || !allow) return;
    }
    await s.setMode(next);
  }

  Widget modeSwitch({bool settings = false}) {
    final locked = s.active || s.working || s.stale;
    final caption = s.tun
        ? (s.mobile
              ? t(
                  'تونل دستگاه  •  تنظیمات VPN',
                  'Device tunnel  •  VPN settings',
                )
              : t(
                  'تونل شبکه  •  نیاز به اجازهٔ مدیر',
                  'Network tunnel  •  Admin approval',
                ))
        : s.system
        ? t(
            'پراکسی سیستم  •  برنامه‌های سازگار',
            'System proxy  •  Compatible apps',
          )
        : 'SOCKS5 + HTTP   ·   $proxyEndpoint';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 355),
          child: DecoratedBox(
            decoration: box(
              const Color(0xff111a31),
              17,
              const Color(0xff33405e),
            ),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Row(
                  children: [
                    for (final (id, label, icon) in [
                      ('proxy', 'Proxy', L.cable),
                      ('tun', 'TUN', L.shield),
                    ])
                      Expanded(
                        child: Semantics(
                          selected: s.mode == id,
                          button: true,
                          child: Material(
                            color: s.mode == id
                                ? const Color(0xff34364c)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(13),
                            child: InkWell(
                              key: ValueKey('mode-$id'),
                              borderRadius: BorderRadius.circular(13),
                              onTap: locked ? null : () => chooseMode(id),
                              child: SizedBox(
                                height: 40,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      icon,
                                      size: 17,
                                      color: s.mode == id
                                          ? (s.active ? mint : peach)
                                          : pale,
                                    ),
                                    const SizedBox(width: 8),
                                    txt(
                                      label,
                                      14,
                                      s.mode == id ? ink : pale,
                                      FontWeight.w800,
                                    ),
                                    if (s.mode == id && locked) ...[
                                      const SizedBox(width: 8),
                                      const Icon(
                                        L.lockKeyhole,
                                        size: 12,
                                        color: pale,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (!settings)
          InkWell(
            onTap: () => go(3),
            child: Padding(
              padding: const EdgeInsets.only(top: 5, bottom: 3),
              child: s.directIran
                  ? txt(
                      t(
                        'ایران مستقیم  •  سایر مقصدها از سرور',
                        'Iran direct  •  Other traffic via server',
                      ),
                      12,
                      peach,
                    )
                  : txt(caption, 12, pale),
            ),
          ),
      ],
    );
  }
}
