part of '../main.dart';

extension Preferences on _Shell {
  Widget settings() {
    Widget row(IconData icon, String name, Widget tail) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 19, color: blue),
          gap,
          Expanded(child: Text(name, style: style(14))),
          tail,
        ],
      ),
    );
    Widget group(String name, List<Widget> children) => Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          txt(name, 13, pale, FontWeight.w700),
          gap,
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
            decoration: box(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ],
      ),
    );
    Widget drop(String prop, Map<dynamic, String> choices) =>
        DropdownButton<dynamic>(
          value: prop == 'minutes' ? s.interval : s.data[prop],
          underline: const SizedBox(),
          items: [
            for (final k in choices.keys)
              DropdownMenuItem(value: k, child: txt(choices[k]!, 13, peach)),
          ],
          onChanged: s.working || s.active && prop == 'dns'
              ? null
              : (v) => s.option({prop: v}),
        );
    return ListView(
      padding: const EdgeInsets.only(bottom: 20),
      children: [
        heading(t('تنظیمات', 'Settings'), 0),
        largeGap,
        group(t('اتصال', 'Connection'), [
          modeSwitch(settings: true),
          if (s.active)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                t(
                  'برای تغییر حالت ابتدا اتصال را قطع کن.',
                  'Disconnect to change modes.',
                ),
                style: style(12, pale),
              ),
            ),
          if (!s.tun) ...[
            if (s.host == AppHost.ios)
              Text(
                t(
                  'در iOS پراکسی فقط تا زمانی که برنامه در پیش‌زمینه است کار می‌کند. برای اتصال پایدار TUN را انتخاب کن.',
                  'Local proxy requires Vayu in the foreground on iOS. Use TUN for background operation.',
                ),
                style: style(13, peach),
              ),
            if (s.host.systemProxy)
              row(
                L.globe,
                t('پراکسی سیستم', 'System proxy'),
                Switch(
                  value: s.system,
                  onChanged: s.active || s.working
                      ? null
                      : (v) async {
                          if (!v ||
                              await confirm(
                                t('پراکسی SOCKS', 'SOCKS proxy'),
                                t(
                                  'هنگام اتصال، پراکسی SOCKS شبکهٔ فعلی مک تغییر می‌کند. فقط برنامه‌های سازگار از این مسیر استفاده می‌کنند. با قطع اتصال تنظیمات قبلی برمی‌گردد.',
                                  'During a session Vayu updates SOCKS for the current network. Only proxy-aware apps use it. Disconnect to restore previous settings.',
                                ),
                                t('فعال کن', 'Enable'),
                              ))
                            await s.option({'system': v});
                        },
                ),
              ),
            Text(
              t(
                '\nدر برنامهٔ مقصد، SOCKS5 یا HTTP را روی نشانی زیر تنظیم کن. فقط برنامه‌های تنظیم‌شده از پراکسی استفاده می‌کنند. این پورت بدون رمز برای برنامه‌های همین دستگاه در دسترس است.',
                '\nSet SOCKS5 or HTTP in the app you want to route. Only configured apps use the proxy. The port is open to other apps on this device without a password.',
              ),
              style: style(13, pale),
            ),
            row(
              L.cable,
              proxyEndpoint,
              actionIcon(L.copy, t('کپی', 'Copy'), () {
                Clipboard.setData(const ClipboardData(text: proxyEndpoint));
                toast(t('کپی شد', 'Copied'));
              }),
            ),
          ] else if (s.host.worker) ...[
            gap,
            Text(
              s.host == AppHost.windows
                  ? t(
                      'TUN از Wintun استفاده می‌کند و نیاز به دسترسی مدیر ویندوز دارد.',
                      'TUN uses Wintun and requires Windows administrator rights.',
                    )
                  : t(
                      'برای TUN به مجوز CAP_NET_ADMIN و دسترسی به /dev/net/tun نیاز است. DNS سیستم تغییر نمی‌کند.',
                      'TUN requires CAP_NET_ADMIN and access to /dev/net/tun. System DNS stays unchanged.',
                    ),
              style: style(13, pale),
            ),
            gap,
          ] else if (s.host == AppHost.macOS) ...[
            gap,
            Text(
              t(
                'مک موقع اتصال برای ساخت رابط موقت utun و مسیرهای IPv4 و IPv6 اجازهٔ مدیر می‌خواهد. تنظیمات DNS و پراکسی سیستم تغییر نمی‌کنند. شبکهٔ محلی، DNS و مسیرهای اختصاصی ممکن است خارج از تونل باشند. قبل از تغییر شبکه قطع کن.',
                'macOS requests admin approval on connect to create a temporary utun interface and IPv4 and IPv6 routes. System proxy and DNS stay unchanged. Local networks, DNS and more specific routes may bypass TUN. Disconnect before changing networks.',
              ),
              style: style(13, pale),
            ),
            gap,
          ] else ...[
            if (s.host.exclusions)
              row(
                L.layoutGrid,
                t('برنامه‌های خارج از VPN', 'Bypass VPN'),
                TextButton(
                  onPressed: s.active || s.working ? null : selectApps,
                  child: Text(
                    (s.data['excluded'] ?? []).isEmpty
                        ? t('انتخاب', 'Select')
                        : s.data['excluded'].length.toString(),
                  ),
                ),
              ),
            row(
              L.globe,
              t('سرور DNS', 'DNS server'),
              drop('dns', {
                '1.1.1.1': '1.1.1.1',
                '8.8.8.8': '8.8.8.8',
                '9.9.9.9': '9.9.9.9',
              }),
            ),
            Text(
              t(
                'دستگاه از رابط VPN استفاده می‌کند. حل نام اولیهٔ سرور خارج از تونل انجام می‌شود.',
                'The device routes through the VPN interface. Initial endpoint DNS runs outside the tunnel.',
              ),
              style: style(13, pale),
            ),
            gap,
          ],
          if (s.active)
            ValueListenableBuilder<int>(
              valueListenable: s.counters,
              builder: (_, __, ___) => Column(
                children: [
                  const Divider(),
                  row(
                    L.arrowDownLeft,
                    t('کل دانلود', 'Received'),
                    txt(bytes(s.rx)),
                  ),
                  row(L.arrowUpRight, t('کل آپلود', 'Sent'), txt(bytes(s.tx))),
                ],
              ),
            ),
        ]),
        group(t('اشتراک', 'Subscriptions'), [
          row(
            L.refreshCw,
            t('به‌روزرسانی', 'Auto refresh'),
            drop('minutes', {
              0: t('دستی', 'Manual'),
              5: t('۵ دقیقه', '5 minutes'),
              15: t('۱۵ دقیقه', '15 minutes'),
              60: t('ساعتی', 'Hourly'),
              360: t('۶ ساعت', '6 hours'),
              1440: t('روزانه', 'Daily'),
            }),
          ),
          Text(
            s.interval == 0
                ? t('بررسی خودکار خاموش است.', 'Automatic checks are off.')
                : s.host == AppHost.android
                ? t(
                    'در پس‌زمینه، اندروید زمان اجرا را تعیین می‌کند. حداقل فاصله ۱۵ دقیقه است و در باتری کم، بررسی به تعویق می‌افتد.',
                    'Android schedules background checks at least 15 minutes apart and can defer them on low battery.',
                  )
                : t('هنگام استفاده از برنامه.', 'While using the app.'),
            style: style(12, pale),
          ),
          row(
            L.zap,
            t('آماده‌سازی سرورها', 'Prepare servers'),
            Switch(
              value: s.prepare,
              onChanged: s.working || s.interval == 0
                  ? null
                  : (enabled) async {
                      if (!enabled) {
                        await s.option({'ready': false});
                      } else if (await allowChecks(preparing: true)) {
                        if (!s.prepare) await s.option({'ready': true});
                      }
                    },
            ),
          ),
          Text(
            t(
              'در حالت قطع، تا ۳ سرور اشتراک با HTTPS بررسی می‌شوند. سرورهای سالم برای اتصال هوشمند اولویت می‌گیرند.',
              'When disconnected, check up to 3 subscription servers over HTTPS and prioritize healthy ones for Smart connect.',
            ),
            style: style(12, pale),
          ),
          row(
            L.globe,
            'User-Agent',
            drop('agent', {
              'Vayu/0.4': 'Vayu',
              'v2rayNG/1.10': 'v2rayNG',
              'v2rayN/7': 'v2rayN',
            }),
          ),
        ]),
        group(t('برنامه', 'App'), [
          row(
            L.languages,
            t('زبان', 'Language'),
            drop('language', {'fa': 'فارسی', 'en': 'English'}),
          ),
          row(
            L.shieldCheck,
            t('حریم خصوصی', 'Privacy'),
            actionIcon(
              L.info,
              t('جزئیات', 'Details'),
              () => showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(t('حریم خصوصی', 'Privacy')),
                  content: SingleChildScrollView(
                    child: Text(
                      t(
                        'کانفیگ‌ها روی همین دستگاه رمزگذاری می‌شوند. برنامه گزارش ترافیک ذخیره نمی‌کند. ارائه‌دهندهٔ اشتراک و سرور انتخابی ممکن است داده‌های اتصال را ببینند. تست اتصال از Cloudflare و Google استفاده می‌کند. کانفیگ‌های فاقد رمزنگاری انتقال می‌توانند اطلاعات را آشکار کنند. فقط از منابع مطمئن استفاده کن.',
                        'Profiles are encrypted on this device. No traffic logs are stored by the app. Subscription providers and selected servers may see connection data. Tests use Cloudflare and Google. Unencrypted profiles may expose data. Use trusted providers only.',
                      ),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: Text(t('بستن', 'Close')),
                    ),
                  ],
                ),
              ),
            ),
          ),
          row(L.info, 'Vayu  0.5.0', txt('Xray 26.12.22', 12, pale)),
        ]),
      ],
    );
  }
}
