part of 'store.dart';

extension Integration on Vayu {
  bool get failover =>
      data['failover'] == true && data['healthConsent'] == true;
  bool get unreachable => session?['route'] == -1;
  bool get onBackup => (session?['route'] ?? 0) > 0;
  Json? get routedNode {
    final primary = current;
    final index = session?['route'] ?? 0;
    final key = index > 0 ? session!['standbys'][index - 1] : session?['id'];
    return _index[key] ?? primary;
  }

  void applyObservation(Json statuses) {
    final token = session;
    if (token == null || token['standbys'] == null) return;
    final count = (token['standbys'] as List).length + 1;
    final route = preferredRelay(statuses, count);
    if ((token['route'] ?? 0) == route) return;
    token['route'] = route;
    token['checked'] = 0;
    token.remove('ms');
    update();
  }

  Future<void> refreshNetwork() async {
    try {
      final String? name;
      if (mobile || host == AppHost.macOS) {
        name = await platform.invokeMethod<String>('network');
      } else {
        final devices = await NetworkInterface.list();
        name =
            devices.any(
              (i) => RegExp(
                r'^(wl|wi-fi|wireless)',
                caseSensitive: false,
              ).hasMatch(i.name),
            )
            ? 'wifi'
            : 'wired';
      }
      if (name != null && name != ranking.network) {
        ranking.network = name;
        _ageTimer?.cancel();
        _ageTimer = null;
        if (loaded) update();
      }
    } catch (_) {
      // A host without connectivity information uses the default profile.
    }
  }

  Future<void> login([bool? enable]) async {
    if (host != AppHost.macOS) return;
    try {
      loginEnabled = await platform.invokeMethod<bool>('login', enable) == true;
      if (enable != null && enable != loginEnabled) throw Problem('login');
      if (loaded) update();
    } catch (_) {
      if (enable != null)
        message(
          t(
            'تنظیمات ورود به سیستم مک را بررسی کن.',
            'Check Login Items in System Settings.',
          ),
        );
    }
  }

  void menuStatus() {
    if (host != AppHost.macOS || _lifecycle == null || disposed) return;
    unawaited(
      platform
          .invokeMethod<void>('status', {
            'active': active,
            'down': bytes(down),
            'up': bytes(up),
            'fa': fa,
          })
          .catchError((_) {}),
    );
  }

  Future<void> takeShortcut() async {
    if (!loaded || locked || disposed || working || toggle == null) return;
    try {
      if (await platform.invokeMethod<bool>('takeQuick') == true) {
        if (active) await tick();
        if (!disposed) await toggle?.call();
      }
    } catch (_) {}
  }

  Future<void> networkChanged(bool wake) async {
    _networkDebounce?.cancel();
    final before = wake ? _sleepingSession ?? session : session;
    _networkDebounce = Timer(const Duration(seconds: 3), () async {
      if (disposed || working || _recovering) return;
      if (host == AppHost.android && !_visible) {
        _resumeNetwork = active;
        return;
      }
      final old = ranking.network;
      await refreshNetwork();
      if (disposed ||
          working ||
          (session != before &&
              !(wake && session == null && _sleepingSession == before)) ||
          before == null ||
          data['reconnect'] != true ||
          before['smart'] != true ||
          data['healthConsent'] != true ||
          verifying ||
          (!wake && old == ranking.network && host != AppHost.android))
        return;
      _recovering = true;
      try {
        Future<bool> restoreLostTun() async {
          if (!wake ||
              active ||
              _sleepingSession != before ||
              disposed ||
              working ||
              !automatic ||
              smartPool.isEmpty)
            return false;
          _sleepingSession = null;
          await action(
            'smart',
            () => test(smartPool, fastest: true, selection: scope),
          );
          return true;
        }

        if (await restoreLostTun()) return;
        await checkRoute(silent: true);
        if (await restoreLostTun()) return;
        if (disposed || working || session != before || verified) return;
        // A second independent attempt avoids tearing down a healthy VPN
        // while the physical network is still acquiring an address.
        await Future<void>.delayed(const Duration(seconds: 3));
        if (await restoreLostTun()) return;
        if (disposed || working || session != before || verifying) return;
        await checkRoute(silent: true);
        if (await restoreLostTun()) return;
        if (host == AppHost.android && !_visible) {
          _resumeNetwork = true;
          return;
        }
        if (disposed ||
            working ||
            session != before ||
            verified ||
            smartPool.isEmpty)
          return;
        await action('smart', () async {
          await stop();
          if (!disposed && !cancel)
            await test(smartPool, fastest: true, selection: scope);
        });
      } catch (e) {
        if (!disposed) message(err(e));
      } finally {
        if (wake) _sleepingSession = null;
        _recovering = false;
      }
    });
  }
}
