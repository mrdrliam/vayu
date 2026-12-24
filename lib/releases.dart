import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'engine.dart';
import 'platform/host.dart';

const appVersion = '0.7.1';
const appBuild = 11;
const releaseKey = 'D5+ZaGtVBtIRNUtQp2K9U18sc4g7/uhrGa8dPR65bCc=';
const _releases = 'https://github.com/mrdrliam/vayu/releases';
const packages = {
  AppHost.android: 'Vayu-Android-arm64.apk',
  AppHost.macOS: 'Vayu-macOS-AppleSilicon.zip',
  AppHost.windows: 'Vayu-windows-x64.zip',
  AppHost.linux: 'Vayu-linux-x64.tar.gz',
};
final _version = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:-beta\.(\d+))?$');

int compareVersion(String a, String b) {
  final left = _version.firstMatch(a)!;
  final right = _version.firstMatch(b)!;
  for (int i = 1; i <= 4; i++) {
    final x = left[i], y = right[i];
    if (x == y) continue;
    if (x == null) return 1;
    if (y == null) return -1;
    final result = int.parse(x).compareTo(int.parse(y));
    if (result != 0) return result;
  }
  return 0;
}

class Release {
  final String version, notes, name, digest;
  final int build, size;
  const Release._(
    this.version,
    this.build,
    this.notes,
    this.name,
    this.digest,
    this.size,
  );
  Uri get uri => Uri.parse('$_releases/download/v$version/$name');
  bool get newer => newerThan(appVersion, appBuild);
  bool newerThan(String installedVersion, int installedBuild) =>
      build > installedBuild && compareVersion(version, installedVersion) > 0;
  static Future<Release> parse(
    List<int> raw,
    AppHost host, {
    required bool beta,
    String publicKey = releaseKey,
  }) async {
    final envelope = jsonDecode(utf8.decode(raw));
    final payload = base64Decode(envelope['payload']);
    final sig = Signature(
      base64Decode(envelope['signature']),
      publicKey: SimplePublicKey(
        base64Decode(publicKey),
        type: KeyPairType.ed25519,
      ),
    );
    if (!await Ed25519().verify(payload, signature: sig))
      throw const FormatException('signature');
    final json = jsonDecode(utf8.decode(payload));
    final String version = json['version'];
    final channel = version.contains('-beta.') ? 'beta' : 'stable';
    if (!_version.hasMatch(version) ||
        json['channel'] != channel ||
        !beta && channel != 'stable') {
      throw const FormatException('channel');
    }
    final file = json['files'][host.name];
    final String name = file['name'], digest = file['sha256'];
    final int size = file['size'];
    if (name != packages[host] ||
        size < 1 ||
        size > 200 << 20 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest))
      throw const FormatException('file');
    return Release._(version, json['build'], json['notes'], name, digest, size);
  }

  Future<bool> valid(File file) async =>
      await file.exists() &&
      await file.length() == size &&
      (await sha256.bind(file.openRead()).single).toString() == digest;
}

class ReleaseClient {
  final AppHost host;
  ReleaseClient(this.host);
  HttpClient? _active;
  void cancel() => _active?.close(force: true);

  static bool trusted(Uri url) =>
      url.scheme == 'https' &&
      url.userInfo.isEmpty &&
      url.port == 443 &&
      const {
        'api.github.com',
        'github.com',
        'release-assets.githubusercontent.com',
        'objects.githubusercontent.com',
      }.contains(url.host);

  Stream<List<int>> _read(Uri uri, int limit) async* {
    final client = _active = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..userAgent = 'Vayu/$appVersion';
    const wait = Duration(seconds: 20);
    try {
      for (int i = 0; i < 6; i++) {
        if (!trusted(uri)) throw const FormatException('host');
        final req = await client.getUrl(uri).timeout(wait);
        req.followRedirects = false;
        final res = await req.close().timeout(wait);
        if (res.isRedirect) {
          uri = uri.resolve(res.headers.value('location')!);
          continue;
        }
        if (res.statusCode != 200 || res.contentLength > limit)
          throw const FormatException('response');
        var received = 0;
        await for (final chunk in res.timeout(wait)) {
          received += chunk.length;
          if (received > limit) throw const FormatException('size');
          yield chunk;
        }
        return;
      }
      throw const FormatException('redirect');
    } finally {
      client.close(force: true);
      if (_active == client) _active = null;
    }
  }

  Future<List<int>> _get(String url, int limit) async {
    final bytes = <int>[];
    await for (final block in _read(Uri.parse(url), limit)) {
      bytes.addAll(block);
    }
    return bytes;
  }

  Future<Release> latest({required bool beta}) async {
    final stable = await Release.parse(
      await _get('$_releases/latest/download/vayu-update.json', 65536),
      host,
      beta: false,
    );
    if (!beta) return stable;
    final index = await _get(
      'https://api.github.com/repos/mrdrliam/vayu/releases?per_page=12',
      1500000,
    );
    final versions =
        [
              for (final entry in jsonDecode(utf8.decode(index)) as List)
                if (entry['prerelease'] == true &&
                    entry['draft'] != true &&
                    (entry['tag_name'] as String).startsWith('v'))
                  (entry['tag_name'] as String).substring(1),
            ]
            .where(
              (v) =>
                  _version.hasMatch(v) &&
                  v.contains('-beta.') &&
                  compareVersion(v, stable.version) > 0,
            )
            .toList()
          ..sort(compareVersion);
    if (versions.isEmpty) return stable;
    final tag = versions.last;
    final release = await Release.parse(
      await _get('$_releases/download/v$tag/vayu-update.json', 65536),
      host,
      beta: true,
    );
    if (release.version != tag) throw const FormatException('tag');
    return release;
  }

  // Android may recreate the activity while the installer or Settings is open.
  // Never rely on file presence alone when restoring the Install action.
  Future<File?> cachedApk(Release release) async {
    if (host != AppHost.android) return null;
    try {
      final dir = Directory(
        (await platform.invokeMethod<String>('updateDir'))!,
      );
      final file = File.fromUri(dir.uri.resolve(release.name));
      return await release.valid(file) ? file : null;
    } on FileSystemException {
      return null;
    }
  }

  Future<File> download(Release release, void Function(int) progress) async {
    final dir = host == AppHost.android
        ? Directory((await platform.invokeMethod<String>('updateDir'))!)
        : await Directory.systemTemp.createTemp('vayu-');
    final target = File.fromUri(dir.uri.resolve(release.name));
    if (await release.valid(target)) return target;
    final staging = File(target.path + '.partial');
    try {
      int total = 0, last = -1;
      final stream = _read(release.uri, release.size).map((chunk) {
        total += chunk.length;
        final percent = total * 100 ~/ release.size;
        if (last != percent) {
          last = percent;
          progress(percent);
        }
        return chunk;
      });
      await stream.pipe(staging.openWrite());
      if (!await release.valid(staging)) throw const FormatException('digest');
      return await staging.rename(target.path);
    } finally {
      if (await staging.exists()) await staging.delete();
    }
  }

  Future<String> install(Release release, File file) async {
    if (!await release.valid(file)) throw const FormatException('digest');
    if (host == AppHost.android)
      return await platform.invokeMethod<String>('install', file.path) ??
          'invalid';
    if (host == AppHost.macOS) {
      return await platform.invokeMethod<String>('install', {
            'path': file.path,
            'sha256': release.digest,
            'build': release.build,
          }) ??
          'invalid';
    }
    final result = host == AppHost.windows
        ? await Process.run('explorer.exe', ['/select,', file.path])
        : await Process.run('xdg-open', [file.parent.path]);
    if (host == AppHost.linux && result.exitCode != 0)
      throw const FormatException('open');
    return 'archive';
  }
}
