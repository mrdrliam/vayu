part of 'store.dart';

// Work is opportunistic. The user can always take the core back immediately.
extension Maintenance on Vayu {
  void _onState(AppLifecycleState state) {
    final visible = state == AppLifecycleState.resumed;
    if (visible == _visible) return;
    _visible = visible;
    _timers();
    if (visible) {
      unawaited(_resume());
    } else {
      unawaited(cancelMaintenance());
    }
  }

  Future<void> _resume() async {
    _idleSamples = 0;
    if (!working) await refreshNetwork();
    if (active) await tick();
    if (_resumeNetwork && !disposed) {
      _resumeNetwork = false;
      await networkChanged(false);
    }
    if (_visible && !disposed) {
      if (!active && ranking.history.isNotEmpty) update();
      unawaited(checkVersion());
      await checkAuto();
    }
  }

  void _timers() {
    if (!_visible || disposed) {
      if (host != AppHost.macOS || !active || disposed) {
        _statsTimer?.cancel();
        _statsTimer = null;
      }
      _feedTimer?.cancel();
      _feedTimer = null;
      _ageTimer?.cancel();
      _ageTimer = null;
      return;
    }
    if (active) {
      _statsTimer ??= Timer.periodic(const Duration(seconds: 1), (_) => tick());
    } else {
      _statsTimer?.cancel();
      _statsTimer = null;
    }
    if (interval > 0 && groups.any(_remote)) {
      _feedTimer ??= Timer.periodic(
        Duration(minutes: interval),
        (_) => checkAuto(),
      );
    } else {
      _feedTimer?.cancel();
      _feedTimer = null;
    }
    if (!active &&
        !working &&
        _ageTimer == null &&
        ranking.history.isNotEmpty) {
      final time = now;
      final expiry = ranking.history.values
          .map((q) => q.checked + freshMs)
          .where((at) => at > time)
          .fold<int?>(null, (a, b) => a == null ? b : min(a, b));
      if (expiry != null) {
        _ageTimer = Timer(Duration(milliseconds: expiry - time + 500), () {
          _ageTimer = null;
          if (!active && !working) update();
        });
      }
    }
  }

  bool _remote(Json group) =>
      (group['url'] as String? ?? '').startsWith('https://');

  int get _jobPeriod => groups.any(_remote) ? interval : 0;

  Future<void> _schedule() async {
    if (host != AppHost.android || _scheduling || _headless || disposed) return;
    _scheduling = true;
    try {
      while (_scheduled != _jobPeriod && !disposed) {
        final minutes = _jobPeriod;
        await platform.invokeMethod<void>('scheduleRefresh', minutes);
        _scheduled = minutes;
      }
    } catch (_) {
      // The visible app still refreshes when system jobs are unavailable.
      _scheduled = null;
    } finally {
      _scheduling = false;
    }
  }

  Future<void> cancelMaintenance() async {
    _generation++;
    _downloading?.close(force: true);
    _backgroundCheck?.cancel();
    try {
      await _probing;
    } catch (_) {
      // A failed probe must not block a user-initiated operation.
    }
  }

  Future<void> checkAuto({bool background = false}) async {
    if (disposed ||
        locked ||
        working ||
        stale ||
        interval <= 0 ||
        (!background && !_visible) ||
        !groups.any(_remote))
      return;
    if (_maintenance != null) return _maintenance;
    final token = _generation;
    // A scheduled check must not replace a manual error or steal focus.
    final job = _refreshDue(token).catchError((Object _) {});
    _maintenance = job;
    try {
      await job;
    } finally {
      _maintenance = null;
    }
  }

  bool _valid(int token) =>
      !disposed && token == _generation && !working && !locked;

  Future<void> _refreshDue(int token) async {
    final budget = Stopwatch()..start();
    final pending =
        groups.where(_remote).where((g) {
          final checked = (g['checked'] ?? g['updated'] ?? 0) as int;
          final retry = (g['retryAt'] ?? 0) as int;
          return (now - checked >= interval * 60000 || checked > now + 60000) &&
              (now >= retry || retry > now + 3600000);
        }).toList()..sort(
          (a, b) => ((a['checked'] ?? a['updated'] ?? 0) as int).compareTo(
            b['checked'] ?? b['updated'] ?? 0,
          ),
        );
    for (final group in pending) {
      if (!_valid(token) || budget.elapsed.inSeconds >= 40) break;
      try {
        final fresh = await _download(group, token);
        if (fresh == null || !_valid(token)) continue;
        await _install(group, fresh);
      } catch (_) {
        if (!_valid(token)) return;
        // A bad or truncated response leaves the last good profiles intact.
        final failures = min(5, (group['failures'] as int? ?? 0) + 1);
        await _install(group, {
          ...group,
          'failures': failures,
          'retryAt': now + min(60, interval * (1 << (failures - 1))) * 60000,
        });
      } finally {
        _downloading = null;
      }
    }
    if (!_valid(token) || active || !prepare || budget.elapsed.inSeconds >= 60)
      return;
    if (now - (data['preparedAt'] ?? 0) < interval * 60000) return;
    // Only the subscription pool is eligible. Local imports remain manual.
    final subscribed = <String>{
      for (final g in groups.where(_remote))
        for (final Json n in g['nodes']) nodeId(n),
    };
    final pool = (automatic ? smartPool : nodes)
        .where(
          (n) =>
              subscribed.contains(nodeId(n)) &&
              publicCandidate(n) &&
              encrypted(n),
        )
        .toList();
    if (pool.isEmpty ||
        pool.where((n) => ranking.of(n)?.good == true).take(2).length >= 2)
      return;
    final picks = ranking
        .plan(pool, ranking.winner(data))
        .where((n) => ranking.of(n)?.fresh != true)
        .take(3)
        .toList();
    if (picks.isEmpty) return;
    final check = _backgroundCheck = newCheck();
    final results = <Json, int>{};
    try {
      // A tiny, cancellable batch shares the core with manual tests and
      // never starts a VPN, changes the selected server or connects the user.
      _probing = check.batch(
        picks,
        quick: true,
        result: (n, ms) => results[n] = ms,
      );
      await _probing;
      if (!_valid(token) || active) return;
      results.forEach((n, ms) => ranking.record(n, ms));
      await commit({'quality': ranking.snapshot(nodes), 'preparedAt': now});
    } finally {
      _probing = null;
      _backgroundCheck = null;
    }
  }

  Future<Json?> _download(Json group, int token) async {
    final populated = (group['nodes'] as List).isNotEmpty;
    final response = await fetchSubscription(
      group['url'],
      data['agent'],
      group['authorization'] ?? '',
      populated ? group : null,
      (client) => _downloading = client,
    );
    if (!_valid(token)) return null;
    final text = response.text;
    final digest = text == null ? group['digest'] : hash(text);
    final changed = text != null && (!populated || digest != group['digest']);
    final fresh =
        <String, dynamic>{
            ...group,
            'checked': now,
            'digest': digest,
            'info': response.info ?? group['info'] ?? '',
            'etag': response.etag ?? (text == null ? group['etag'] : null),
            'modified':
                response.modified ?? (text == null ? group['modified'] : null),
          }
          ..remove('failures')
          ..remove('retryAt');
    if (!changed) return fresh;
    final parsed = await parseNodes(text, canceled: () => !_valid(token));
    return {
      ...fresh,
      'updated': now,
      'nodes': parsed.nodes,
      'skipped': parsed.rejected,
    };
  }

  Future<void> _install(Json original, Json next) async {
    // A feed edited or deleted during a download must never be recreated.
    final out = groups.toList();
    final index = out.indexWhere((g) => identical(original, g));
    if (index < 0) return;
    out[index] = next;
    final selected = data['selected'];
    final previous = current;
    final stillPresent = out.any(
      (g) => (g['nodes'] as List).any((n) => nodeId(n) == selected),
    );
    // Keep an active connection's identity until it disconnects.
    if (active && !stillPresent) return;
    if (session?['standbys'] != null) {
      final remaining = {
        for (final g in out)
          for (final Json n in g['nodes']) nodeId(n),
      };
      if (!(session!['standbys'] as List).every(remaining.contains)) return;
    }
    final incoming = (next['nodes'] as List).cast<Json>();
    await commit({
      'groups': out,
      if (!stillPresent && incoming.isNotEmpty)
        'selected': nodeId(
          incoming
                  .where((n) => previous != null && title(previous) == title(n))
                  .firstOrNull ??
              incoming.first,
        ),
    });
  }
}
