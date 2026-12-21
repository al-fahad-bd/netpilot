// Runs inside the real macOS app against the real NetworkBridge + HotspotCore.
// Requires Internet Sharing to be ON with at least one client connected.
// Adapts to the helper: without it, policy calls must be refused; with it
// running, shaping must be reported available. It never changes any policy.
//
//   flutter test integration_test -d macos

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:netpilot/core/models/network_models.dart';
import 'package:netpilot/data/native/native_network_backend.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final backend = NativeNetworkBackend();
  var helper = ServiceStatusModel.unknown;

  testWidgets('bridge speaks protocol v3', (_) async {
    await backend.checkProtocol();
  });

  testWidgets('reports the helper registration state', (_) async {
    helper = await backend.getServiceStatus();
    expect(
      helper.embedded,
      isTrue,
      reason: 'hotspot-helper must be in the bundle',
    );
    expect(helper.state, isNot(ServiceState.unavailable));
    if (helper.state != ServiceState.enabled) expect(helper.running, isFalse);
    // ignore: avoid_print
    print(
      'helper: state=${helper.state.name} running=${helper.running} '
      'version=${helper.version} error=${helper.error}',
    );
  });

  testWidgets('detects Internet Sharing from the live system', (_) async {
    final s = await backend.getNetworkStatus();
    expect(
      s.internetSharingEnabled,
      isTrue,
      reason: 'turn Internet Sharing on for this test',
    );
    expect(s.lanInterface, startsWith('bridge'));
    expect(s.gateway, isNotNull);
    expect(
      s.trafficShapingAvailable,
      helper.running,
      reason: 'shaping is available exactly when the helper answers',
    );
    expect(s.helperServiceRunning, helper.running);
    // ignore: avoid_print
    print(
      'status: lan=${s.lanInterface} subnet=${s.subnet} upstream=${s.upstreamInterface} '
      'internet=${s.internetAvailable}',
    );
  });

  testWidgets('lists real hotspot clients by MAC', (_) async {
    final devices = await backend.getDevices();
    expect(
      devices,
      isNotEmpty,
      reason: 'connect at least one client to the hotspot',
    );
    for (final d in devices) {
      expect(d.id, startsWith('mac:'));
      expect(d.statsAvailable, isFalse); // filled in by the traffic stream
      // ignore: avoid_print
      print(
        'device: ${d.id} ${d.hostname ?? '-'} ${d.ipAddress ?? '-'} '
        'online=${d.isConnected} v6=${d.ipv6Addresses.length} policy=${d.policyState.name}',
      );
    }
    expect(devices.where((d) => d.isConnected), isNotEmpty);
  });

  testWidgets('interfaces include the hotspot bridge', (_) async {
    final ifs = await backend.getNetworkInterfaces();
    expect(ifs.any((i) => i.role == 'Hotspot bridge'), isTrue);
  });

  testWidgets('live traffic stream ticks about once per second', (_) async {
    final got = await backend
        .trafficStream()
        .take(3)
        .toList()
        .timeout(const Duration(seconds: 10));
    expect(got, hasLength(3));
    expect(got.every((s) => s.sharingActive), isTrue);
    expect(got.every((s) => s.perDeviceAvailable == helper.running), isTrue);
    final gap = got[2].timestamp.difference(got[1].timestamp).inMilliseconds;
    expect(gap, inInclusiveRange(700, 1500));
    // ignore: avoid_print
    print(
      'traffic: ${got.map((s) => '↓${s.totalDownloadBps} ↑${s.totalUploadBps}').join('  ')}',
    );
  });

  testWidgets('history reads are consistent with what the helper recorded', (
    _,
  ) async {
    final st = await backend.getHistoryStatus();
    expect(st.recording, helper.running);
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    final week = await backend.getDailyUsage(
      from: day.subtract(const Duration(days: 6)),
      to: day,
    );
    // Without a database there is no history at all; with one, every day is listed.
    expect(week.length, st.available ? 7 : 0);
    if (st.available) {
      expect(week.first.day, day.subtract(const Duration(days: 6)));
      expect(week.last.day, day);
    }
    final perDevice = await backend.getDeviceUsage(from: day, to: day);
    // ignore: avoid_print
    print(
      'history: available=${st.available} recording=${st.recording} '
      'retention=${st.retentionDays}d size=${st.sizeBytes} '
      'week=${week.map((d) => d.totalBytes).toList()} devices=${perDevice.length}',
    );
  });

  testWidgets('policy changes are refused honestly without the helper', (
    _,
  ) async {
    if (helper.running) {
      markTestSkipped('helper is running: refusal path not applicable');
      return;
    }
    final caps = await backend.getCapabilities();
    expect(caps.available, isFalse);
    final r = await backend.applyDeviceLimit(
      deviceId: 'mac:d2:7a:39:06:05:df',
      downloadLimitBps: 5000000,
      uploadLimitBps: 2000000,
    );
    expect(r.success, isFalse);
    expect(r.verified, isFalse);
    expect(r.errorCode, 'HELPER_UNAVAILABLE');
    expect(r.errorMessage, contains('background service'));
    expect(
      r.errorMessage,
      contains(
        'sudo hotspotctl limit d2:7a:39:06:05:df --down 5000000 --up 2000000',
      ),
    );
  });

  testWidgets('invalid arguments are rejected by native validation', (_) async {
    final bad = await backend.applyDeviceLimit(
      deviceId: 'mac:nope',
      downloadLimitBps: 1,
      uploadLimitBps: 1,
    );
    expect(bad.errorCode, 'INVALID_ARGUMENT');
    final tooLow = await backend.applyDeviceLimit(
      deviceId: 'mac:d2:7a:39:06:05:df',
      downloadLimitBps: 10,
      uploadLimitBps: 0,
    );
    expect(tooLow.errorCode, 'INVALID_ARGUMENT');
  });
}
