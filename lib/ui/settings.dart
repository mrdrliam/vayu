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
          value: switch (prop) {
            'minutes' => s.interval,
            'macDns' => s.macDns,
            _ => s.data[prop],
          },
          underline: const SizedBox(),
          items: [
            for (final k in choices.keys)
              DropdownMenuItem(value: k, child: txt(choices[k]!, 13, peach)),
          ],
          onChanged:
              s.working || s.active && (prop == 'dns' || prop == 'macDns')
              ? null
              : (v) => s.option({prop: v}),
        );
    return ListView(
      controller: settingsScroll,
      padding: const EdgeInsets.only(bottom: 20),
      children: [
        heading(t('تنظیمات', 'Settings'), 0),
        largeGap,
        if (s.release case final release?)
          group(t('نسخهٔ جدید آماده است', 'Update available'), [
            row(
              L.shieldCheck,
              'Vayu  ' + release.version,
              txt(bytes(release.size), 12, mint),
            ),
            Text(release.notes, style: style(13, pale)),
            gap,
            if (s.progress case final percent?) ...[
              row(
                L.arrowDownLeft,
                percent == 100
                    ? t('بررسی صحت فایل…', 'Verifying file…')
                    : t('در حال دانلود', 'Downloading'),
                txt('$percent%', 13, mint),
              ),
              LinearProgressIndicator(
                value: percent / 100,
                color: mint,
                backgroundColor: edge,
              ),
            ] else if (s.checking)
              const LinearProgressIndicator()
            else if (s.package == null)
              primary(
                t('دانلود نسخه', 'Download'),
                L.arrowDownLeft,
                s.getPackage,
              )
            else if (s.active)
              Text(
                t(
                  'برای نصب ابتدا اتصال را قطع کن.',
                  'Disconnect before installing.',
                ),
                style: style(13, peach),
              )
            else ...[
              row(
                L.circleCheck,
                t('صحت فایل تأیید شد', 'Package verified'),
                const Icon(L.check, size: 18, color: mint),
              ),
              primary(
                s.host.worker
                    ? t('نمایش بسته', 'Show package')
                    : t('نصب نسخه', 'Install update'),
                L.check,
                s.working
                    ? null
                    : () async {
                        if (s.host.worker ||
                            await confirm(
                              t('نصب به‌روزرسانی', 'Install update'),
                              s.host == AppHost.macOS
                                  ? t(
                                      'وایو جایگزین و دوباره اجرا می‌شود.',
                                      'Replace Vayu and restart the app?',
                                    )
                                  : t(
                                      'فایل تأیید شده است. نصب‌کنندهٔ اندروید باز می‌شود.',
                                      'The package is verified. Open the Android installer?',
                                    ),
                              t('ادامه', 'Continue'),
                            )) {
                          await s.installPackage();
                        }
                      },
              ),
            ],
            gap,
          ]),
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
            row(
              L.globe,
              t('DNS تونل', 'Tunnel DNS'),
              drop('macDns', {
                'auto': t('خودکار', 'Automatic'),
                '1.1.1.1': 'Cloudflare',
                '8.8.8.8': 'Google',
                'original': t('بدون تغییر', 'Unchanged'),
              }),
            ),
            Text(switch (s.macDns) {
              'auto' => t(
                'برای پیدا کردن آدرس سایت‌ها، وایو از طریق تونل ابتدا Cloudflare و در صورت خطا Google را با DNS روی HTTPS امتحان می‌کند.',
                'For website addresses, Vayu uses DNS over HTTPS through the tunnel. It tries Cloudflare first and Google if that fails.',
              ),
              'original' => t(
                'درخواست‌های DNS به مقصد اصلی می‌روند. بعضی سرورهای DNS از داخل تونل پاسخ نمی‌دهند.',
                'DNS requests keep their original destination. Some resolvers may not respond through the tunnel.',
              ),
              _ => t(
                'وایو آدرس سایت‌ها را از سرویس انتخاب‌شده با DNS روی HTTPS از طریق تونل می‌گیرد.',
                'Vayu requests website addresses from this provider over HTTPS through the tunnel.',
              ),
            }, style: style(13, pale)),
            gap,
            Text(
              t(
                'تنظیمات DNS مک تغییر نمی‌کند. این گزینه فقط برای درخواست‌های پورت ۵۳ داخل تونل است. DNS محلی و مسیرهای اختصاصی ممکن است خارج از تونل باشند.',
                'This setting only affects port 53 inside TUN. Mac DNS settings stay unchanged. Local DNS and specific routes may bypass the tunnel.',
              ),
              style: style(13, pale),
            ),
            gap,
          ] else ...[
            if (s.host.exclusions)
              row(
                L.layoutGrid,
                s.data['onlyApps'] == true
                    ? t('فقط این برنامه‌ها', 'Only selected apps')
                    : t('برنامه‌های خارج از VPN', 'Bypass VPN'),
                TextButton(
                  onPressed: s.active || s.working ? null : selectApps,
                  child: Text(
                    (s.data[s.data['onlyApps'] == true
                                    ? 'included'
                                    : 'excluded'] ??
                                [])
                            .isEmpty
                        ? t('انتخاب', 'Select')
                        : s
                              .data[s.data['onlyApps'] == true
                                  ? 'included'
                                  : 'excluded']
                              .length
                              .toString(),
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
        group(t('مسیریابی', 'Routing'), [
          row(
            L.globe,
            t('عبور مستقیم ایران', 'Direct access to Iran'),
            Switch(
              key: const ValueKey('direct-iran'),
              value: s.directIran,
              onChanged: s.active || s.working
                  ? null
                  : (v) => s.option({'directIran': v}),
            ),
          ),
          Text(
            t(
              'دامنه‌های ایرانی در GeoSite و IPهای ایران در GeoIP مستقیم وصل می‌شوند و IP واقعی‌ات را می‌بینند. بقیهٔ ترافیک وایو از سرور انتخابی می‌گذرد.',
              'Iranian domains in GeoSite and Iranian IPs in GeoIP connect directly and can see your real IP. Other Vayu traffic uses the selected server.',
            ),
            style: style(13, pale),
          ),
          gap,
          Text(
            s.active
                ? t(
                    'برای تغییر مسیر، اتصال را قطع کن.',
                    'Disconnect to change routing.',
                  )
                : t(
                    'شامل ‎.ir و ‎.ایران، در هر دو حالت TUN و Proxy',
                    'Includes .ir and .ایران in TUN and Proxy',
                  ),
            style: style(12, s.directIran ? peach : pale),
          ),
          gap,
        ]),
        group(t('اتصال هوشمند ۲', 'Smart connect 2'), [
          row(
            L.activity,
            t('تعویض هنگام اختلال', 'Automatic failover'),
            Switch(
              value: s.failover,
              onChanged: s.working || s.active
                  ? null
                  : (v) async {
                      if (!v || await allowChecks())
                        await s.option({'failover': v});
                    },
            ),
          ),
          Text(
            t(
              'در اتصال هوشمند، مسیر اصلی و حداکثر دو پشتیبان تأییدشده از همین فهرست هر ۴۵ ثانیه با Cloudflare بررسی می‌شوند. هنگام خرابی، اتصال‌های جدید به مسیر سالم می‌روند.',
              'Smart connections check the primary and up to two verified backups from the same selection via Cloudflare every 45 seconds. New connections use a healthy route.',
            ),
            style: style(12, pale),
          ),
          if (s.host == AppHost.macOS || s.host == AppHost.android) ...[
            row(
              L.refreshCw,
              s.host == AppHost.macOS
                  ? t('اتصال مجدد پس از بیداری', 'Reconnect on wake')
                  : t(
                      'اتصال مجدد با تغییر شبکه',
                      'Reconnect on network change',
                    ),
              Switch(
                value: s.data['reconnect'] == true,
                onChanged: s.working ? null : (v) => s.option({'reconnect': v}),
              ),
            ),
            Text(
              t(
                'اگر بررسی مسیر هوشمند دو بار ناموفق باشد، وایو دوباره وصل می‌شود. در این فاصله ترافیک ممکن است از تونل خارج شود.',
                'After two failed checks, Vayu reconnects the smart session. Traffic may bypass the tunnel during restart.',
              ),
              style: style(12, pale),
            ),
          ],
          gap,
          Text(
            t(
              'رتبه‌بندی با سرعت واقعی دانلود، پایداری، تأخیر، نوسان و نرخ موفقیت انجام می‌شود.',
              'Ranking uses observed download speed, stability, latency, jitter and success rate.',
            ),
            style: style(12, pale),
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
          if (s.host == AppHost.macOS)
            row(
              L.power,
              t('اجرا هنگام ورود به مک', 'Open at login'),
              Switch(value: s.loginEnabled, onChanged: s.login),
            ),
          if (!s.mobile)
            row(
              L.zap,
              t('میانبر اتصال', 'Toggle connection'),
              txt(
                s.host == AppHost.macOS ? '⇧⌘V' : 'Ctrl + Shift + V',
                13,
                peach,
              ),
            ),
          if (s.host == AppHost.android)
            Text(
              t(
                'برای اتصال سریع، کاشی وایو را به تنظیمات سریع یا ویجت آن را به صفحهٔ خانه اضافه کن.',
                'Add the Vayu Quick Settings tile or the home screen widget to toggle your connection.',
              ),
              style: style(12, pale),
            ),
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
          if (s.host == AppHost.android)
            row(
              L.activity,
              t('سرعت در اعلان', 'Notification speed'),
              TextButton(
                onPressed: () async {
                  try {
                    await platform.invokeMethod<void>('notifications');
                  } catch (_) {}
                },
                child: Text(t('مجوز اعلان', 'Permission')),
              ),
            ),
        ]),
        group(t('به‌روزرسانی وایو', 'Vayu updates'), [
          row(
            L.info,
            'Vayu  $appVersion  ·  $appBuild',
            txt('Xray 26.12.22', 12, pale),
          ),
          if (s.host != AppHost.ios && !s.checking) ...[
            if (s.releaseCheckFailed)
              Text(
                t(
                  'نسخهٔ جدید بررسی نشد. دوباره تلاش کن.',
                  'Update check failed. Try again.',
                ),
                style: style(12, peach),
              )
            else if (s.lastReleaseCheck case final time?)
              row(
                s.release == null ? L.circleCheck : L.arrowDownLeft,
                s.release == null
                    ? t('وایو به‌روز است', 'Vayu is up to date')
                    : t('نسخهٔ جدید موجود است', 'Update available'),
                txt(TimeOfDay.fromDateTime(time).format(context), 12, mint),
              ),
          ],
          if (s.host == AppHost.ios)
            Text(
              t(
                'نسخهٔ iOS به نصب با امضای اپل نیاز دارد.',
                'Install iOS releases with your Apple provisioning profile.',
              ),
              style: style(12, pale),
            )
          else ...[
            row(
              L.refreshCw,
              t('بررسی خودکار', 'Automatic checks'),
              Switch(
                value: s.autoCheck,
                onChanged: s.updating || s.working
                    ? null
                    : (v) async {
                        await s.option({'checkApp': v});
                        if (v) await s.checkVersion(manual: true);
                      },
              ),
            ),
            row(
              L.arrowDownLeft,
              t('دانلود خودکار', 'Automatic downloads'),
              Switch(
                value: s.autoDownload && s.autoCheck,
                onChanged: s.updating || s.working || !s.autoCheck
                    ? null
                    : (v) async {
                        await s.option({'downloadApp': v});
                        if (v && s.release != null && s.package == null)
                          await s.getPackage();
                      },
              ),
            ),
            row(
              L.layers,
              t('کانال انتشار', 'Channel'),
              DropdownButton<bool>(
                underline: const SizedBox(),
                value: s.beta,
                items: [
                  DropdownMenuItem(
                    value: false,
                    child: txt(t('پایدار', 'Stable'), 13, peach),
                  ),
                  DropdownMenuItem(
                    value: true,
                    child: txt(t('آزمایشی', 'Beta'), 13, peach),
                  ),
                ],
                onChanged: s.updating || s.working
                    ? null
                    : (v) async {
                        if (v == null || v == s.beta) return;
                        await s.option({'beta': v});
                        s.release = null;
                        s.package = null;
                        await s.checkVersion(manual: true);
                      },
              ),
            ),
            Text(
              t(
                'هنگام استفاده از برنامه، هر ۱۲ ساعت نسخهٔ امضاشده در گیت‌هاب بررسی می‌شود. دانلود خودکار ممکن است از اینترنت همراه استفاده کند. نصب با تأیید تو انجام می‌شود.',
                'While open, Vayu checks GitHub for signed releases every 12 hours. Automatic downloads may use mobile data. Installation requires your approval.',
              ),
              style: style(12, pale),
            ),
            if (s.release != null)
              TextButton(
                onPressed: () => settingsScroll.animateTo(
                  0,
                  duration: const Duration(milliseconds: 330),
                  curve: Curves.easeOutCubic,
                ),
                child: Text(t('مشاهدهٔ نسخهٔ جدید', 'View update')),
              ),
            TextButton(
              onPressed: s.updating ? null : () => s.checkVersion(manual: true),
              child: Text(
                s.checking
                    ? t('در حال بررسی…', 'Checking…')
                    : t('بررسی نسخهٔ جدید', 'Check for updates'),
              ),
            ),
          ],
        ]),
      ],
    );
  }
}
