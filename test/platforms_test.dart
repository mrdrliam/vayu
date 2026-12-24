import 'package:flutter_test/flutter_test.dart';
import 'package:vayu/engine.dart';
import 'package:vayu/platform/desktop.dart';
import 'package:vayu/platform/host.dart';
import 'package:vayu/store.dart';

void main() {
  test('Each native host exposes only supported settings', () {
    for (final host in AppHost.values) {
      final state = Vayu(host: host)..data['system'] = true;
      expect(state.tun, {AppHost.ios, AppHost.android}.contains(host));
      expect(state.system, host == AppHost.macOS);
      expect(host.exclusions, host == AppHost.android);
      expect(host.worker, {AppHost.windows, AppHost.linux}.contains(host));
      state.dispose();
    }
  });

  for (final windows in [false, true]) {
    final name = windows ? 'Windows' : 'Linux';
    Json runtime(bool tun) => desktopConfig(
      runtimeConfig(
        {
          'protocol': 'trojan',
          'settings': {'address': 'host.example'},
        },
        24444,
        tun,
      ),
      windows: windows,
      resolver: '9.9.9.9',
    );
    test('$name tunnel owns both address families and protects its uplink', () {
      final config = runtime(true);
      final inbound = config['inbounds'].single;
      expect(inbound['protocol'], 'tun');
      expect(inbound['listen'], isNull);
      final settings = inbound['settings'];
      expect(settings['autoOutboundsInterface'], 'auto');
      expect(
        settings['autoSystemRoutingTable'],
        windows
            ? ['0.0.0.0/0', '::/0']
            : ['0.0.0.0/1', '128.0.0.0/1', '::/1', '8000::/1'],
      );
      expect(settings['dns'], windows ? ['9.9.9.9'] : null);
    });
    test('$name proxy stays on loopback with no TUN routes', () {
      final inbound = runtime(false)['inbounds'].single;
      expect(inbound['port'], proxyPort);
      expect(inbound['listen'], '127.0.0.1');
      expect(inbound['settings']['autoSystemRoutingTable'], isNull);
    });
  }
}
