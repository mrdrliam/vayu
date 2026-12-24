part of '../main.dart';

extension Dashboard on _Shell {
  Widget home({Widget? progress}) => LayoutBuilder(
    builder: (context, c) {
      final topInset = edgeHome ? MediaQuery.paddingOf(context).top : 0.0;
      final h = math.max(c.maxHeight - topInset, wide ? 464.0 : 490.0);
      final footer = h < 570 ? 207.0 : (h < 690 ? 230.0 : 258.0);
      final hero = h - footer;
      final selected = s.routedNode;
      final active = s.active;
      final idleAuto = s.automatic && !active && selected != null;
      final scopeCount = idleAuto ? s.smartPool.length : 0;
      final seeding =
          (s.busy == 'seed' || s.busy == 'refresh') && selected == null;
      final waiting = s.defaultPending && selected == null;
      final busy =
          seeding ||
          s.busy == 'connect' ||
          s.busy == 'stop' ||
          s.busy == 'smart';
      final status = seeding
          ? t('دریافت اشتراک', 'Fetching servers')
          : s.verifying
          ? t('بررسی مسیر…', 'Checking route…')
          : s.busy == 'smart'
          ? t('یافتن بهترین مسیر', 'Finding a route')
          : busy
          ? (s.busy == 'stop'
                ? t('در حال قطع', 'Stopping')
                : t('در حال اتصال', 'Connecting'))
          : active
          ? (s.unreachable
                ? t('مسیرها در دسترس نیستند', 'Routes unavailable')
                : s.onBackup
                ? t('مسیر پشتیبان', 'Backup route')
                : s.verified
                ? t('مسیر تأیید شد', 'Route verified')
                : s.session?['ms'] == -1
                ? t('بدون پاسخ', 'Check failed')
                : s.tun
                ? t('تونل فعال است', 'TUN active')
                : s.system
                ? t('پراکسی سیستم فعال است', 'System proxy active')
                : t('پراکسی محلی فعال است', 'Local proxy active'))
          : waiting
          ? t('اشتراک در دسترس نیست', 'Feed unavailable')
          : t('قطع است', 'Disconnected');
      final action = active
          ? t('قطع اتصال', 'Disconnect')
          : waiting
          ? t('دریافت مجدد', 'Retry')
          : selected == null
          ? t('افزودن سرور', 'Add server')
          : idleAuto
          ? t('اتصال هوشمند', 'Smart connect')
          : t('اتصال', 'Connect');
      final disk = (hero * .375).clamp(102.0, 170.0);
      final top = wide ? hero * .095 : (hero < 375 ? 59.0 : 70.0);
      final color = wide ? const Color(0xff10182d) : bg;
      // Only the landscape extends under the status bar. The scrollable
      // controls have their own viewport below the camera and system icons.
      final sceneHeight = h + topInset;
      final backdrop = <Widget>[
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: topInset + hero + 65,
          child: Image.asset(
            'assets/dawn.png',
            fit: BoxFit.fill,
            cacheWidth: s.host == AppHost.android && !wide
                ? (c.maxWidth * MediaQuery.devicePixelRatioOf(context))
                      .round()
                      .clamp(480, 960)
                : null,
            excludeFromSemantics: true,
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: sceneHeight,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: const [
                  Color(0x66040d24),
                  Color(0x22080f24),
                  Colors.transparent,
                ],
                stops: [0, .28, (topInset + hero - 34) / sceneHeight],
              ),
            ),
          ),
        ),
      ];
      final controls = SingleChildScrollView(
        child: SizedBox(
          height: h,
          child: Stack(
            children: [
              if (!edgeHome) ...backdrop,
              // The lower fade travels with the footer on short screens.
              Positioned.fill(
                top: hero - 34,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, color],
                      stops: [0, (34 + 65) / (footer + 34)],
                    ),
                  ),
                ),
              ),
              if (!wide) header(),
              Positioned(
                top: top,
                left: 8,
                right: 8,
                child: Column(
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: active && s.session?['ms'] != -1
                                  ? mint
                                  : peach,
                            ),
                          ),
                          gap,
                          Flexible(
                            child: txt(
                              status,
                              wide ? 20 : 18,
                              ink,
                              FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    RepaintBoundary(
                      child: ValueListenableBuilder<int>(
                        valueListenable: s.seconds,
                        builder: (_, __, ___) => Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            s.duration,
                            style: style(15, const Color(0xffd4ddfc)).copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              letterSpacing: 2.2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                top:
                    (top + 61 + math.max(26.0, (hero - top - 60 - disk) * .30)),
                left: 0,
                right: 0,
                child: Center(
                  child: Power(
                    d: disk,
                    label: s.busy == 'smart' && !active
                        ? t('توقف', 'Stop')
                        : busy
                        ? t('صبر کن', 'Wait')
                        : action,
                    busy: busy,
                    on: active && !s.unreachable && s.session?['ms'] != -1,
                    tap: s.busy == 'smart' && !active
                        ? s.cancelTests
                        : s.working
                        ? null
                        : () => active
                              ? s.action('stop', s.stop)
                              : waiting
                              ? s.retryDefault()
                              : selected == null
                              ? openImport()
                              : idleAuto
                              ? runTest(s.smartPool, fastest: true, home: true)
                              : connectSelected(),
                  ),
                ),
              ),
              Positioned(
                bottom: 0,
                left: wide ? 24 : 20,
                right: wide ? 24 : 20,
                height: footer,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    RepaintBoundary(
                      child: ValueListenableBuilder<int>(
                        valueListenable: s.counters,
                        builder: (_, __, ___) => Row(
                          children: [
                            stat(
                              L.arrowDownLeft,
                              t('دانلود', 'Download'),
                              s.down,
                              mint,
                            ),
                            Container(height: 32, width: 1, color: edge),
                            stat(
                              L.arrowUpRight,
                              t('آپلود', 'Upload'),
                              s.up,
                              peach,
                            ),
                          ],
                        ),
                      ),
                    ),
                    modeSwitch(),
                    Material(
                      color: const Color(0xff1a243d),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(21),
                        side: const BorderSide(color: Color(0xff333f5a)),
                      ),
                      child: InkWell(
                        onTap: () => waiting
                            ? go(2)
                            : selected == null
                            ? openImport()
                            : go(1),
                        borderRadius: BorderRadius.circular(21),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 15,
                          ),
                          child: Row(
                            children: [
                              if (idleAuto)
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: box(
                                    peach.withValues(alpha: .11),
                                    14,
                                    Colors.transparent,
                                  ),
                                  child: const Icon(
                                    L.zap,
                                    color: peach,
                                    size: 21,
                                  ),
                                )
                              else
                                badge(selected),
                              const SizedBox(width: 13),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    txt(
                                      waiting
                                          ? feedName
                                          : idleAuto
                                          ? t(
                                              'انتخاب خودکار',
                                              'Automatic selection',
                                            )
                                          : selected == null
                                          ? t(
                                              'انتخاب سرور',
                                              'Add your first server',
                                            )
                                          : title(selected),
                                      16,
                                      ink,
                                      FontWeight.w700,
                                    ),
                                    const SizedBox(height: 3),
                                    txt(
                                      waiting
                                          ? t(
                                              'اشتراک پیش‌فرض',
                                              'Default subscription',
                                            )
                                          : idleAuto
                                          ? t(
                                              '$scopeCount سرور  •  سرعت و پایداری',
                                              '$scopeCount servers  •  Speed & reliability',
                                            )
                                          : selected == null
                                          ? t(
                                              'لینک اشتراک، کانفیگ یا تصویر QR',
                                              'Subscription, profile or QR image',
                                            )
                                          : active &&
                                                s.failover &&
                                                s.session?['smart'] == true
                                          ? t(
                                              'پشتیبان آماده  •  ' +
                                                  (s
                                                              .session?['standbys']
                                                              ?.length ??
                                                          0)
                                                      .toString(),
                                              'Ready backups  •  ' +
                                                  (s
                                                              .session?['standbys']
                                                              ?.length ??
                                                          0)
                                                      .toString(),
                                            )
                                          : '\u2066${s.subtitle(selected)}\u2069',
                                      12,
                                      pale,
                                    ),
                                  ],
                                ),
                              ),
                              gap,
                              if (s.activeDelay != null)
                                txt(
                                  '\u2066${s.activeDelay} ms\u2069',
                                  12,
                                  mint,
                                ),
                              Icon(
                                selected == null
                                    ? L.plus
                                    : s.fa
                                    ? L.chevronLeft
                                    : L.chevronRight,
                                size: 20,
                                color: ink,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
      if (!edgeHome) return controls;
      return Stack(
        children: [
          ...backdrop,
          Positioned.fill(top: topInset, child: controls),
          if (progress != null)
            Positioned(top: topInset, left: 0, right: 0, child: progress),
        ],
      );
    },
  );

  Widget stat(IconData icon, String label, int? speed, Color color) => Expanded(
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 35,
          height: 35,
          decoration: BoxDecoration(
            color: color.withValues(alpha: .12),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 21, color: color),
        ),
        gap,
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              txt(label, 12, pale),
              const SizedBox(height: 2),
              Directionality(
                textDirection: TextDirection.ltr,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    speed == null ? '— KB/s' : bytes(speed) + '/s',
                    style: style(16, ink, FontWeight.w700).copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
