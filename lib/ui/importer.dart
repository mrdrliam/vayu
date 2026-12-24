part of '../main.dart';

class Importer extends StatefulWidget {
  final Vayu store;
  final bool sub, scan;
  final Json? replace;
  const Importer(this.store, this.sub, this.scan, this.replace, {super.key});
  @override
  State<Importer> createState() => _Importer();
}

class _Importer extends State<Importer> {
  Vayu get s => widget.store;
  String t(String p, String en) => s.t(p, en);
  final input = TextEditingController(), name = TextEditingController();
  String? issue;
  final auth = TextEditingController();
  bool waiting = false;
  @override
  void initState() {
    super.initState();
    if (widget.replace != null) {
      input.text = widget.replace!['url'];
      name.text = widget.replace!['name'];
      auth.text = widget.replace!['authorization'] ?? '';
    }
    if (widget.scan)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) pick();
      });
  }

  @override
  void dispose() {
    input.dispose();
    auth.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    try {
      final result = await pickQR();
      if (result != null && mounted)
        setState(() {
          input.text = result;
          issue = null;
        });
    } catch (_) {
      if (mounted) setState(() => issue = s.err(Problem('qr')));
    }
  }

  Future<void> save() async {
    if (waiting) return;
    if (widget.replace != null &&
        auth.text.isNotEmpty &&
        auth.text == widget.replace!['authorization'] &&
        Uri.tryParse(input.text.trim())?.authority !=
            Uri.tryParse(widget.replace!['url'])?.authority) {
      setState(() {
        auth.clear();
        issue = t(
          'میزبان تغییر کرده است. هدر قبلی پاک شد.',
          'Host changed. The previous authorization header was cleared.',
        );
      });
      return;
    }
    setState(() {
      waiting = true;
      issue = null;
    });
    try {
      if (widget.sub && !input.text.trim().startsWith('https://'))
        throw Problem('https');
      if (s.working) throw Problem('busy');
      s.busy = 'import';
      try {
        await s.importText(
          input.text,
          name: name.text.trim(),
          replace: widget.replace,
          authorization: auth.text.trim(),
        );
      } finally {
        s.busy = null;
        s.update();
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted)
        setState(() {
          waiting = false;
          issue = s.err(e);
        });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !waiting,
    child: Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      backgroundColor: card,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(21),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: txt(
                      widget.sub
                          ? t('افزودن اشتراک', 'Add subscription')
                          : t('افزودن سرور', 'Add server'),
                      20,
                      ink,
                      FontWeight.w800,
                    ),
                  ),
                  actionIcon(
                    L.x,
                    t('بستن', 'Close'),
                    waiting ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
              gap,
              Text(
                widget.sub
                    ? t(
                        'لینک مستقیم HTTPS اشتراک را وارد کن.',
                        'Enter the direct HTTPS subscription URL.',
                      )
                    : t(
                        'لینک اشتراک، کانفیگ تکی یا چند خط را وارد کن.',
                        'Paste a subscription, one profile or a list of links.',
                      ),
                style: style(14, pale),
              ),
              largeGap,
              TextField(
                controller: input,
                textDirection: TextDirection.ltr,
                enableSuggestions: false,
                autocorrect: false,
                enabled: !waiting,
                minLines: 3,
                maxLines: 5,
                style: style(14),
                decoration: InputDecoration(
                  hintText: widget.sub
                      ? 'https://…'
                      : 'https://…   vless://…   vmess://…',
                  hintTextDirection: TextDirection.ltr,
                ),
              ),
              gap,
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: waiting
                        ? null
                        : () async {
                            final v = await Clipboard.getData('text/plain');
                            if (mounted)
                              setState(() {
                                input.text = v?.text ?? '';
                                issue = null;
                              });
                          },
                    icon: const Icon(L.clipboard, size: 17),
                    label: Text(t('جای‌گذاری', 'Paste')),
                  ),
                  TextButton.icon(
                    onPressed: waiting ? null : pick,
                    icon: const Icon(L.qrCode, size: 17),
                    label: Text(t('تصویر QR', 'QR image')),
                  ),
                ],
              ),
              gap,
              TextField(
                controller: name,
                enabled: !waiting,
                maxLength: 64,
                decoration: InputDecoration(
                  hintText: t('نام گروه (اختیاری)', 'Group name (optional)'),
                  counterText: '',
                ),
              ),
              if (widget.sub) ...[
                gap,
                TextField(
                  controller: auth,
                  enabled: !waiting,
                  textDirection: TextDirection.ltr,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    hintText: t(
                      'هدر Authorization (اختیاری)',
                      'Authorization header (optional)',
                    ),
                  ),
                ),
              ],
              if (issue != null) ...[
                gap,
                Semantics(
                  liveRegion: true,
                  child: Text(issue!, style: style(14, peach)),
                ),
              ],
              largeGap,
              Text(
                t(
                  'فقط از منبع مورد اعتماد وارد کن. داده‌ها روی دستگاه رمزگذاری می‌شوند.',
                  'Use trusted sources. Profiles are encrypted on this device.',
                ),
                style: style(12, pale),
              ),
              gap,
              if (waiting)
                const SizedBox(
                  height: 48,
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                primary(t('ذخیره', 'Save'), L.check, save),
            ],
          ),
        ),
      ),
    ),
  );
}
