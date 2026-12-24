import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'engine.dart';
import 'health.dart';
import 'releases.dart';
import 'store.dart';
import 'platform/host.dart';
import 'platform/desktop.dart';
part 'ui/actions.dart';
part 'ui/design.dart';
part 'ui/home.dart';
part 'ui/icons.dart';
part 'ui/importer.dart';
part 'ui/modes.dart';
part 'ui/power.dart';
part 'ui/servers.dart';
part 'ui/settings.dart';
part 'ui/subscriptions.dart';

// A scheduled Android job can run with no Activity and no visible Flutter UI.
@pragma('vm:entry-point')
Future<void> refreshSubscriptions() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = Vayu(host: AppHost.android);
  try {
    await store.init(headless: true);
    await store.checkAuto(background: true);
  } finally {
    store.dispose();
    await platform.invokeMethod<void>('finished');
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final host = AppHost.detect();
  if (host == AppHost.android) {
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }
  if (host.worker) platform = DesktopChannel();
  runApp(Client(Vayu(host: host)..init()));
}

// Android draws the system glyphs over our dark surfaces, including with
// three-button navigation. Keep this above the navigator and its dialogs.
const androidBars = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  systemStatusBarContrastEnforced: false,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarDividerColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarContrastEnforced: false,
);

class Client extends StatelessWidget {
  final Vayu state;
  const Client(this.state, {super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (ctx, _) => MaterialApp(
      title: 'Vayu',
      debugShowCheckedModeBanner: false,
      locale: Locale(state.fa ? 'fa' : 'en'),
      supportedLocales: const [Locale('fa'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        fontFamily: 'Manrope',
        fontFamilyFallback: const ['Vazir'],
        scaffoldBackgroundColor: bg,
        colorScheme: const ColorScheme.dark(
          primary: peach,
          onPrimary: bg,
          surface: card,
          onSurface: ink,
          secondary: mint,
          outline: edge,
        ),
        focusColor: blue.withValues(alpha: .25),
        dividerColor: edge,
        iconTheme: const IconThemeData(color: pale),
        snackBarTheme: const SnackBarThemeData(
          backgroundColor: Color(0xff303d59),
          contentTextStyle: TextStyle(color: ink, fontFamily: 'Vazir'),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xff0e1527),
          hintStyle: style(14, pale),
          contentPadding: const EdgeInsets.all(14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: const BorderSide(color: edge),
          ),
        ),
      ),
      builder: state.host == AppHost.android
          ? (_, child) => AnnotatedRegion<SystemUiOverlayStyle>(
              value: androidBars,
              child: child!,
            )
          : null,
      home: state.host.worker
          ? CallbackShortcuts(
              bindings: {
                const SingleActivator(
                  LogicalKeyboardKey.keyV,
                  control: true,
                  shift: true,
                ): () =>
                    state.toggle?.call(),
              },
              child: Focus(autofocus: true, child: Shell(state)),
            )
          : Shell(state),
    ),
  );
}

class Shell extends StatefulWidget {
  final Vayu store;
  const Shell(this.store, {super.key});
  @override
  State<Shell> createState() => _Shell();
}

class _Shell extends State<Shell> {
  void change(VoidCallback task) => setState(task);
  Vayu get s => widget.store;
  String t(String p, String en) => s.t(p, en);
  final search = TextEditingController();
  final settingsScroll = ScrollController(keepScrollOffset: false);
  int page = 0, filter = 0;
  String query = '', source = '';
  bool wide = false;
  bool get edgeHome => s.host == AppHost.android && !wide && page == 0;
  @override
  void initState() {
    super.initState();
    s.toggle = quick;
  }

  Future<void> quick() async {
    if (!mounted ||
        !s.loaded ||
        s.working ||
        s.locked ||
        ModalRoute.of(context)?.isCurrent != true)
      return;
    if (s.active) return s.action('stop', s.stop);
    if (s.current == null) {
      go(1);
      return;
    }
    if (s.automatic) return runTest(s.smartPool, fastest: true, home: true);
    return connectSelected();
  }

  @override
  void dispose() {
    s.toggle = null;
    settingsScroll.dispose();
    search.dispose();
    super.dispose();
  }

  void go(int n) {
    FocusScope.of(context).unfocus();
    setState(() {
      page = n;
    });
  }

  void reset() {
    query = '';
    filter = 0;
    source = '';
    search.clear();
  }

  void toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          behavior: SnackBarBehavior.floating,
          width: wide ? 410 : null,
          showCloseIcon: true,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    wide = MediaQuery.sizeOf(context).width >= 880;
    if (s.alert != null) {
      final msg = s.alert!;
      s.alert = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) toast(msg);
      });
    }
    if (!s.loaded)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (s.locked)
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(L.lockKeyhole, size: 46),
              largeGap,
              Text(
                t(
                  'دسترسی به مخزن امن ممکن نیست.',
                  'Cannot access the secure vault.',
                ),
              ),
              largeGap,
              primary(t('تلاش دوباره', 'Retry'), L.refreshCw, () {
                s.locked = false;
                s.init();
              }),
            ],
          ),
        ),
      );
    final content = !wide && page == 0
        ? const SizedBox.shrink()
        : page == 3
        ? settings()
        : page == 2
        ? subscriptions()
        : servers();
    final progress = const {'seed', 'refresh', 'test', 'smart'}.contains(s.busy)
        ? LinearProgressIndicator(
            minHeight: 2,
            value: s.all == 0 || s.busy == 'smart' || s.rechecking
                ? null
                : s.completed / s.all,
          )
        : null;
    return PopScope(
      canPop: page == 0,
      onPopInvokedWithResult: (did, _) {
        if (!did) go(0);
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          top: !edgeHome,
          child: Column(
            children: [
              if (s.host == AppHost.macOS)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => platform.invokeMethod('drag'),
                  child: const SizedBox(height: 29, width: double.infinity),
                ),
              if (s.stale)
                Material(
                  color: card,
                  child: ListTile(
                    title: Text(
                      t(
                        'پراکسی جلسهٔ قبل هنوز تنظیم است.',
                        'Previous proxy settings need attention.',
                      ),
                    ),
                    trailing: TextButton(
                      onPressed: () => s.action('recover', () async {
                        await platform.invokeMethod('recover');
                        s.stale = false;
                      }),
                      child: Text(t('بازنشانی', 'Restore')),
                    ),
                  ),
                ),
              if (wide || page != 0) header(),
              if (!edgeHome && progress != null) progress,
              Expanded(
                child: wide
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(26, 6, 26, 24),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              flex: 53,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(29),
                                child: ColoredBox(
                                  color: const Color(0xff10182d),
                                  child: home(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 26),
                            Expanded(
                              flex: 47,
                              child: Column(
                                children: [
                                  nav(),
                                  largeGap,
                                  Expanded(child: content),
                                ],
                              ),
                            ),
                          ],
                        ),
                      )
                    : page == 0
                    ? home(progress: edgeHome ? progress : null)
                    : Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        child: content,
                      ),
              ),
              if (!wide) nav(),
            ],
          ),
        ),
      ),
    );
  }

  Widget header() => Padding(
    padding: EdgeInsets.fromLTRB(
      wide ? 28 : 20,
      wide ? 3 : 12,
      wide ? 28 : 20,
      wide ? 19 : 16,
    ),
    child: Row(
      children: [
        mark(),
        const Spacer(),
        TextButton(
          onPressed: () => s.option({'language': s.fa ? 'en' : 'fa'}),
          style: TextButton.styleFrom(
            foregroundColor: ink,
            minimumSize: const Size(44, 44),
          ),
          child: Text(
            s.fa ? 'EN' : 'فا',
            style: style(14, ink, FontWeight.w800),
          ),
        ),
        gap,
        if (wide)
          primary(t('افزودن سرور', 'Add server'), L.plus, openImport)
        else
          actionIcon(
            L.plus,
            t('افزودن', 'Add server'),
            openImport,
            color: ink,
            filled: true,
          ),
      ],
    ),
  );
  Widget nav() {
    final items = [
      (L.house, t('خانه', 'Home')),
      (L.server, t('سرورها', 'Servers')),
      (L.layers, t('اشتراک‌ها', wide ? 'Subscriptions' : 'Feeds')),
      (L.settings2, t('تنظیمات', 'Settings')),
    ];
    return Container(
      padding: EdgeInsets.all(wide ? 5 : 6),
      decoration: wide
          ? box(card, 18)
          : const BoxDecoration(
              border: Border(top: BorderSide(color: edge)),
            ),
      child: Row(
        children: [
          for (int i = wide ? 1 : 0; i < 4; i++)
            Expanded(
              child: Builder(
                builder: (_) {
                  final chosen = (wide && page == 0 ? 1 : page) == i;
                  final text = txt(
                    items[i].$2,
                    wide ? 13 : 12,
                    chosen ? peach : pale,
                    chosen ? FontWeight.w800 : FontWeight.w500,
                  );
                  final available = i == 3 && s.release != null;
                  final symbol = Icon(
                    items[i].$1,
                    color: chosen ? peach : pale,
                    size: wide ? 18 : 22,
                  );
                  final icon = available
                      ? Stack(
                          clipBehavior: Clip.none,
                          children: [
                            symbol,
                            PositionedDirectional(
                              end: -3,
                              top: -3,
                              child: Container(
                                key: const ValueKey('update-available'),
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: mint,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: bg, width: 1.5),
                                ),
                              ),
                            ),
                          ],
                        )
                      : symbol;
                  return Semantics(
                    hint: available
                        ? t('نسخهٔ جدید موجود است', 'Update available')
                        : null,
                    selected: chosen,
                    button: true,
                    child: Material(
                      color: chosen && wide
                          ? const Color(0xff303042)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(13),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(13),
                        onTap: () => go(i),
                        child: SizedBox(
                          height: wide ? 46 : 58,
                          child: wide
                              ? Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    icon,
                                    const SizedBox(width: 7),
                                    Flexible(child: text),
                                  ],
                                )
                              : Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    icon,
                                    const SizedBox(height: 4),
                                    text,
                                  ],
                                ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget badge(Json? n) {
    final flag = n == null
        ? null
        : RegExp(
            r'[\u{1F1E6}-\u{1F1FF}]{2}',
            unicode: true,
          ).firstMatch(title(n))?.group(0);
    final hue = n == null
        ? blue
        : [
            mint,
            blue,
            peach,
            const Color(0xffd1b3ff),
          ][int.parse(nodeId(n)[0], radix: 16) % 4];
    return Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: box(hue.withValues(alpha: .1), 14, Colors.transparent),
      child: flag == null
          ? Icon(n == null ? L.globe : L.server, size: 21, color: hue)
          : Text(flag, style: const TextStyle(fontSize: 24)),
    );
  }
}
