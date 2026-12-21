import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:netpilot/core/models/device_model.dart';
import 'package:netpilot/core/models/network_models.dart';
import 'package:netpilot/core/services/hotspot_service.dart';
import 'package:netpilot/core/utils/formatters.dart';
import 'package:netpilot/data/mock/mock_network_backend.dart';

void main() {
  group('Fmt', () {
    test('rates are decimal bits per second', () {
      expect(Fmt.rate(5000000), '5.0 Mbps');
      expect(Fmt.rate(256000), '256 Kbps');
      expect(Fmt.limit(0), 'Unlimited');
      expect(Fmt.bytes(1500000000), '1.50 GB');
    });

    test('parseMbps validates range', () {
      expect(parseMbps('2.5'), 2500000);
      expect(parseMbps('0'), isNull);
      expect(parseMbps('abc'), isNull);
      expect(parseMbps('0.001'), isNull); // below dummynet minimum
      expect(parseMbps('5000'), isNull); // above 32-bit pipe field
    });
  });

  group('DeviceModel', () {
    test('detects randomized MACs', () {
      expect(
        const DeviceModel(
          id: 'x',
          macAddress: 'd2:7a:39:06:05:df',
        ).hasRandomizedMac,
        isTrue,
      );
      expect(
        const DeviceModel(
          id: 'x',
          macAddress: '88:52:eb:a9:9c:e4',
        ).hasRandomizedMac,
        isFalse,
      );
    });

    test('effective limits respect limitEnabled', () {
      const d = DeviceModel(
        id: 'x',
        downloadLimitBps: 5000000,
        uploadLimitBps: 1000000,
      );
      expect(d.isLimited, isFalse);
      expect(d.effectiveDownloadLimitBps, 0);
      expect(d.copyWith(limitEnabled: true).effectiveDownloadLimitBps, 5000000);
    });

    test('rename can be cleared', () {
      const d = DeviceModel(id: 'x', name: 'A', hostname: 'host');
      expect(d.copyWith(clearName: true).displayName, 'host');
    });
  });

  group('HotspotService with mock backend', () {
    late HotspotService svc;
    late MockNetworkBackend backend;

    setUp(() async {
      Get.testMode = true;
      backend = MockNetworkBackend();
      svc = HotspotService(backend);
      await svc.refresh(); // no live stream in unit tests
    });

    test('mock policies are reported as simulated, never verified', () async {
      final d = svc.devices.firstWhere((d) => d.isConnected && !d.isBlocked);
      final r = await svc.applyLimits(
        d.id,
        downloadBps: 2000000,
        uploadBps: 1000000,
      );
      expect(r.success, isTrue);
      expect(r.verified, isFalse);
      expect(r.simulated, isTrue);
      final after = svc.byId(d.id)!;
      expect(after.policyState, PolicyState.simulated);
      expect(after.downloadLimitBps, 2000000);
    });

    test('unknown device fails cleanly', () async {
      final r = await svc.applyLimits(
        'mac:00:00:00:00:00:00',
        downloadBps: 1000000,
        uploadBps: 0,
      );
      expect(r.success, isFalse);
      expect(r.errorCode, 'DEVICE_NOT_FOUND');
    });

    test('block then unblock', () async {
      final d = svc.devices.firstWhere((d) => !d.isBlocked);
      await svc.setBlocked(d.id, true);
      expect(svc.byId(d.id)!.isBlocked, isTrue);
      await svc.setBlocked(d.id, false);
      expect(svc.byId(d.id)!.isBlocked, isFalse);
    });

    test('mock capabilities declare simulation', () async {
      final caps = await backend.getCapabilities();
      expect(caps, isA<ShaperCapabilities>());
      expect(caps.isSimulated, isTrue);
      expect(backend.isMock, isTrue);
    });
  });
}
