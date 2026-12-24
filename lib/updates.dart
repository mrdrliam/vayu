part of 'store.dart';

extension Upgrades on Vayu {
  bool get autoCheck => data['checkApp'] != false;
  bool get beta => data['beta'] == true;
  bool get autoDownload => data['downloadApp'] == true;
  bool get updating => checking || progress != null;

  Future<void> checkVersion({bool manual = false}) async {
    if (disposed ||
        _headless ||
        locked ||
        updating ||
        host == AppHost.ios ||
        !manual && (!_visible || !autoCheck || now < _nextUpdate))
      return;
    _nextUpdate = now + const Duration(hours: 12).inMilliseconds;
    checking = true;
    update();
    try {
      final result = await releases
          .latest(beta: beta)
          .timeout(const Duration(minutes: 1));
      if (disposed) return;
      final next = result.newer ? result : null;
      final cached = next == null
          ? null
          : host == AppHost.android
          ? await releases.cachedApk(next)
          : release?.digest == next.digest
          ? package
          : null;
      if (disposed) return;
      lastReleaseCheck = DateTime.now();
      releaseCheckFailed = false;
      release = next;
      package = cached;
      if (result.newer) {
        message(
          t(
            'نسخهٔ جدید وایو در تنظیمات آماده است.',
            'A new Vayu release is available in Settings.',
          ),
        );
      } else if (manual) {
        message(t('آخرین نسخه را داری.', 'Vayu is up to date.'));
      }
    } catch (_) {
      releaseCheckFailed = true;
      releases.cancel();
      _nextUpdate = now + const Duration(hours: 1).inMilliseconds;
      if (manual)
        message(
          t(
            'دریافت یا تأیید امضای نسخه ممکن نشد.',
            'Could not fetch or authenticate the release.',
          ),
        );
      return;
    } finally {
      checking = false;
      update();
    }
    if (!disposed &&
        release != null &&
        package == null &&
        autoDownload &&
        autoCheck) {
      await getPackage();
    }
  }

  Future<void> getPackage() async {
    final target = release;
    if (disposed || target == null || updating) return;
    progress = 0;
    update();
    try {
      package = await releases.download(target, (p) {
        progress = p;
        update();
      });
    } catch (_) {
      message(
        t(
          'دانلود یا بررسی صحت فایل انجام نشد.',
          'Download or integrity verification failed.',
        ),
      );
    } finally {
      progress = null;
      update();
    }
  }

  Future<void> installPackage() async {
    final asset = package, target = release;
    if (active || asset == null || target == null || updating) return;
    await action('install', () async {
      try {
        final status = await releases.install(target, asset);
        switch (status) {
          case 'permission':
            message(
              t(
                'اجازهٔ نصب را بده و دوباره روی نصب بزن.',
                'Allow installation and tap Install again.',
              ),
            );
          case 'certificate':
            message(
              t(
                'امضای نصب فعلی متفاوت است. قبل از حذف، از اشتراک‌ها و کانفیگ‌ها پشتیبان بگیر.',
                'Different signing certificate. Back up profiles before uninstalling.',
              ),
            );
          case 'archive':
            message(
              t(
                'برنامه را ببند و بستهٔ تأییدشده را در پوشهٔ جدید باز کن.',
                'Quit Vayu and extract the verified archive into a new folder.',
              ),
            );
          case 'opened':
            break;
          default:
            throw Problem('installer');
        }
      } catch (_) {
        package = null;
        message(
          t(
            'نصب ممکن نشد. دسترسی نصب و فایل نسخه را بررسی کن.',
            'Installation failed. Check permissions and package.',
          ),
        );
      }
    });
  }
}
