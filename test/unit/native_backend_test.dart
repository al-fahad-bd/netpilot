import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:netpilot/core/models/device_model.dart';
import 'package:netpilot/core/models/network_models.dart';
import 'package:netpilot/core/models/schedule_model.dart';
import 'package:netpilot/core/models/traffic_models.dart';
import 'package:netpilot/core/services/hotspot_service.dart';
import 'package:netpilot/data/native/native_network_backend.dart';

/// Mirrors what macos/Runner/NetworkBridge.swift returns (protocol v3).
const _devices = [
  {
    'id': 'mac:d2:7a:39:06:05:df',
    'name': null,
    'hostname': 'Pixel-7',
    'ipAddress': '192.168.2.77',
    'ipv6': ['fd58:cef:d427:203d::77'],
    'macAddress': 'd2:7a:39:06:05:df',
    'isConnected': true,
    'isBlocked': false,
    'limitEnabled': true,
    'downloadLimitBps': 5000000,
    'uploadLimitBps': 2000000,
    'hasStoredPolicy': true,
    'policyVerified': false,
    'leaseExpires': 1797000000000,
  },
  {
    'id': 'mac:0e:f7:70:3f:8a:c1',
    'hostname': null,
    'ipAddress': '192.168.2.79',
    'ipv6': <String>[],
    'macAddress': '0e:f7:70:3f:8a:c1',
    'isConnected': true,
    'isBlocked': false,
    'limitEnabled': false,
    'downloadLimitBps': 0,
    'uploadLimitBps': 0,
    'hasStoredPolicy': false,
    'policyVerified': false,
    'leaseExpires': null,
  },
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(NativeNetworkBackend.methodChannelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  var protocolVersion = 3;
  var sharing = true;
  var helperRunning = false;

  setUp(() {
    calls = [];
    protocolVersion = 3;
    sharing = true;
    helperRunning = false;
    Get.testMode = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'getProtocolVersion':
          return {'version': protocolVersion};
        case 'getNetworkStatus':
          return {
            'internetAvailable': true,
            'internetSharingEnabled': sharing,
            'trafficShapingAvailable': false,
            'helperServiceRunning': false,
            'upstreamInterface': 'en0',
            'lanInterface': 'bridge100',
            'subnet': '192.168.2.0/24',
            'gateway': '192.168.2.1',
          };
        case 'getNetworkInterfaces':
          return [
            {
              'name': 'bridge100',
              'role': 'Hotspot bridge',
              'addresses': ['192.168.2.1'],
              'isUp': true,
              'bytesIn': 1,
              'bytesOut': 2,
            },
          ];
        case 'getConnectedDevices':
          if (!sharing) {
            throw PlatformException(code: 'SHARING_INACTIVE', message: 'off');
          }
          return _devices;
        case 'getShaperCapabilities':
          return {
            'backendName': 'PF + dummynet (privileged helper)',
            'available': false,
            'notes': ['helper missing'],
          };
        case 'getServiceStatus':
          return helperRunning
              ? {
                  'state': 'enabled',
                  'embedded': true,
                  'running': true,
                  'version': '0.5.0',
                  'pid': 412,
                  'startedAt': 1797000000000,
                  'managedDevices': 1,
                }
              : {
                  'state': 'requiresApproval',
                  'embedded': true,
                  'running': false,
                };
        case 'getHistoryStatus':
          return {
            'available': true,
            'recording': helperRunning,
            'retentionDays': 30,
            'oldest': 1797000000000,
            'sizeBytes': 40960,
          };
        case 'getDailyUsage':
          return [
            {
              'day': DateTime(2026, 12, 9).millisecondsSinceEpoch,
              'downloadedBytes': 5000,
              'uploadedBytes': 700,
            },
          ];
        case 'getDeviceUsage':
          return [
            {
              'deviceId': '*other',
              'name': 'Other devices',
              'downloadedBytes': 9,
              'uploadedBytes': 1,
            },
          ];
        case 'getGlobalBudget':
          return {'downloadBps': 0, 'uploadBps': 0, 'active': false};
        case 'setGlobalBudget' when helperRunning:
          final a = (call.arguments as Map).cast<String, Object?>();
          return {
            'downloadBps': a['downloadBps'],
            'uploadBps': a['uploadBps'],
            'active': true,
            'enforced': true,
            'allocatedDownloadBps': a['downloadBps'],
            'allocatedUploadBps': a['uploadBps'],
            'coveredClients': 2,
            'uncoveredClients': 0,
            'problems': <String>[],
          };
        case 'setSchedules' when helperRunning:
          final list = (call.arguments as Map)['schedules'] as List;
          return [
            for (final s in list) {...(s as Map), 'active': false},
          ];
        case 'setGlobalBudget':
        case 'setSchedules':
          throw PlatformException(
            code: 'HELPER_UNAVAILABLE',
            message: 'The background service is not installed.',
          );
        case 'setHistoryRetention' when !helperRunning:
          throw PlatformException(
            code: 'HELPER_UNAVAILABLE',
            message: 'The background service is not installed.',
          );
        case 'applyDeviceLimit' when helperRunning:
          return {
            'success': true,
            'verified': false,
            'problems': ['download traffic is bypassing the shaper'],
            'errorMessage': 'download traffic is bypassing the shaper',
          };
        case 'blockDevice' when helperRunning:
          return {'success': true, 'verified': true, 'problems': <String>[]};
        case 'applyDeviceLimit':
        case 'blockDevice':
          throw PlatformException(
            code: 'HELPER_UNAVAILABLE',
            message: 'The background helper is not installed (Phase 5).',
            details: {'command': 'sudo hotspotctl block d2:7a:39:06:05:df'},
          );
      }
      throw MissingPluginException();
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('protocol mismatch is rejected', () async {
    protocolVersion = 1;
    await expectLater(
      NativeNetworkBackend().checkProtocol(),
      throwsA(isA<PlatformException>()),
    );
  });

  test('devices parse with stored policy marked unverified and no per-device stats', () async {
    final list = await NativeNetworkBackend().getDevices();
    expect(list, hasLength(2));
    final a = list.first;
    expect(a.hostname, 'Pixel-7');
    expect(a.isLimited, isTrue);
    expect(a.downloadLimitBps, 5000000);
    expect(a.policyState, PolicyState.unverified);
    expect(a.statsAvailable, isFalse);
    expect(a.ipv6Addresses, ['fd58:cef:d427:203d::77']);
    expect(list.last.policyState, PolicyState.none);
  });

  test('inactive sharing yields an empty device list, not an error', () async {
    sharing = false;
    expect(await NativeNetworkBackend().getDevices(), isEmpty);
  });

  test(
    'helper-unavailable becomes a structured failure with the Terminal command',
    () async {
      final r = await NativeNetworkBackend().blockDevice(
        'mac:d2:7a:39:06:05:df',
      );
      expect(r.success, isFalse);
      expect(r.verified, isFalse);
      expect(r.errorCode, 'HELPER_UNAVAILABLE');
      expect(r.errorMessage, contains('sudo hotspotctl block'));
      expect(calls.last.arguments, {'deviceId': 'mac:d2:7a:39:06:05:df'});
    },
  );

  test('a rejected change is reverted in the UI and marked failed', () async {
    final svc = HotspotService(NativeNetworkBackend());
    await svc.refresh();
    const id = 'mac:0e:f7:70:3f:8a:c1';
    final r = await svc.applyLimits(
      id,
      downloadBps: 1000000,
      uploadBps: 1000000,
    );
    expect(r.success, isFalse);
    final d = svc.byId(id)!;
    expect(
      d.isLimited,
      isFalse,
      reason: 'optimistic limit must be rolled back',
    );
    expect(d.policyState, PolicyState.failed);
    expect(d.policyError, contains('Terminal'));
    expect(svc.capabilities.value!.available, isFalse);
  });

  test('service status parses SMAppService state', () async {
    var st = await NativeNetworkBackend().getServiceStatus();
    expect(st.state, ServiceState.requiresApproval);
    expect(st.running, isFalse);
    expect(st.label, 'Needs approval');
    helperRunning = true;
    st = await NativeNetworkBackend().getServiceStatus();
    expect(st.running, isTrue);
    expect(st.version, '0.5.0');
    expect(st.managedDevices, 1);
  });

  test('helper verification problems surface on the device', () async {
    final raw = Map<String, dynamic>.from(_devices.first)
      ..['policyVerified'] = false
      ..['policyProblems'] = ['upload dummynet rule not loaded'];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getConnectedDevices') return [raw];
      throw MissingPluginException();
    });
    final d = (await NativeNetworkBackend().getDevices()).single;
    expect(d.policyState, PolicyState.unverified);
    expect(d.policyError, contains('upload dummynet rule'));
    raw['policyVerified'] = true;
    raw['policyProblems'] = <String>[];
    final v = (await NativeNetworkBackend().getDevices()).single;
    expect(v.policyState, PolicyState.verified);
    expect(v.policyError, isNull);
  });

  test(
    'applied but unverified is reported as such, never as verified',
    () async {
      helperRunning = true;
      final svc = HotspotService(NativeNetworkBackend());
      await svc.refresh();
      const id = 'mac:0e:f7:70:3f:8a:c1';
      final r = await svc.applyLimits(id, downloadBps: 1000000, uploadBps: 0);
      expect(r.success, isTrue);
      expect(r.verified, isFalse);
      final d = svc.byId(id)!;
      expect(d.policyState, PolicyState.unverified);
      expect(d.policyError, contains('bypassing'));
      final b = await svc.setBlocked(id, true);
      expect(b.verified, isTrue);
      expect(svc.byId(id)!.policyState, PolicyState.verified);
    },
  );

  test('history is read through the bridge with local day bounds', () async {
    final b = NativeNetworkBackend();
    final st = await b.getHistoryStatus();
    expect(st.available, isTrue);
    expect(st.recording, isFalse);
    expect(st.retentionDays, 30);
    expect(st.oldest, isNotNull);

    final days = await b.getDailyUsage(
      from: DateTime(2026, 12, 9),
      to: DateTime(2026, 12, 10),
      deviceId: 'mac:d2:7a:39:06:05:df',
    );
    expect(days.single.day, DateTime(2026, 12, 9));
    expect(days.single.totalBytes, 5700);
    expect(calls.last.arguments, {
      'from': DateTime(2026, 12, 9).millisecondsSinceEpoch,
      'to': DateTime(2026, 12, 10).millisecondsSinceEpoch,
      'deviceId': 'mac:d2:7a:39:06:05:df',
    });
    final all = await b.getDailyUsage(
      from: DateTime(2026, 12, 9),
      to: DateTime(2026, 12, 9),
    );
    expect(all, hasLength(1));
    expect((calls.last.arguments as Map).containsKey('deviceId'), isFalse);

    final per = await b.getDeviceUsage(
      from: DateTime(2026, 12, 9),
      to: DateTime(2026, 12, 9),
    );
    expect(per.single.deviceId, otherDevicesId);
  });

  test('retention change without the helper fails with the reason', () async {
    await expectLater(
      NativeNetworkBackend().setHistoryRetention(30),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('background service'),
        ),
      ),
    );
  });

  test('global budget is sent in bit/s and read back', () async {
    helperRunning = true;
    final b = await NativeNetworkBackend().setGlobalBudget(
      downloadBps: 40000000,
      uploadBps: 0,
    );
    expect(calls.last.method, 'setGlobalBudget');
    expect(calls.last.arguments, {'downloadBps': 40000000, 'uploadBps': 0});
    expect(b.active, isTrue);
    expect(b.enforced, isTrue);
    expect(b.allocatedDownloadBps, 40000000);
    expect(b.coveredClients, 2);
  });

  test(
    'budget and schedules without the helper fail with the reason',
    () async {
      await expectLater(
        NativeNetworkBackend().setGlobalBudget(
          downloadBps: 1000000,
          uploadBps: 0,
        ),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        NativeNetworkBackend().setSchedules(const []),
        throwsA(isA<StateError>()),
      );
    },
  );

  test('schedules round-trip as weekday masks and minutes', () async {
    helperRunning = true;
    final stored = await NativeNetworkBackend().setSchedules(const [
      ScheduleModel(
        id: 'night',
        deviceId: 'mac:d2:7a:39:06:05:df',
        days: ScheduleDays.weekdays,
        start: TimeOfDay(hour: 22, minute: 30),
        end: TimeOfDay(hour: 7, minute: 0),
        action: ScheduleAction.block,
        downloadLimitBps: 5000000,
      ),
    ]);
    final sent =
        ((calls.last.arguments as Map)['schedules'] as List).single as Map;
    expect(sent['days'], 0x3e);
    expect(sent['startMinute'], 22 * 60 + 30);
    expect(sent['endMinute'], 7 * 60);
    expect(sent['action'], 'block');
    expect(sent['downloadBps'], 0, reason: 'a block carries no limits');
    expect(stored.single.days, ScheduleDays.weekdays);
    expect(stored.single.start, const TimeOfDay(hour: 22, minute: 30));
    expect(
      ScheduleModel.fromJson({
        'id': 'x',
        'deviceId': 'mac:d2:7a:39:06:05:df',
        'days': 0x0a, // Mon + Wed
      }).daysLabel,
      'Mon, Wed',
    );
  });
}
