// MOCK DATA, FOR UI DEVELOPMENT ONLY (Phase 2).
//
// Nothing in this file touches the network. Limits set through it are not
// enforced anywhere: every PolicyResult it returns has simulated = true and
// verified = false, and the UI shows a "Mock data" marker while it is active.
// The real backend (Phase 3) talks to the Swift HotspotCore over platform channels.

import 'dart:async';
import 'dart:math';

import '../../core/models/device_model.dart';
import '../../core/models/network_models.dart';
import '../../core/models/schedule_model.dart';
import '../../core/models/traffic_models.dart';
import '../../core/services/network_backend.dart';
import 'mock_schedules.dart';

class _MockDevice {
  DeviceModel model;
  double downDemand; // bit/s the device "wants"
  double upDemand;
  _MockDevice(this.model, this.downDemand, this.upDemand);
}

class MockNetworkBackend implements NetworkBackend, TrafficShaperService {
  MockNetworkBackend({int seed = 7}) : _rng = Random(seed) {
    final now = DateTime.now();
    DeviceModel d(
      String id,
      String host,
      String ip,
      String mac, {
      bool online = true,
      bool blocked = false,
      int down = 0,
      int up = 0,
      int ageDays = 30,
      int lastSeenMin = 0,
    }) => DeviceModel(
      id: 'mac:$mac',
      hostname: host,
      ipAddress: ip,
      macAddress: mac,
      ipv6Addresses: online
          ? ['fd58:cef:d427:203d::${ip.split('.').last}']
          : const [],
      isConnected: online,
      isBlocked: blocked,
      limitEnabled: down > 0 || up > 0,
      downloadLimitBps: down,
      uploadLimitBps: up,
      firstSeen: now.subtract(Duration(days: ageDays)),
      lastSeen: now.subtract(Duration(minutes: lastSeenMin)),
    );

    for (final m in [
      d(
        'a',
        'Developer-A-MacBook-Pro',
        '192.168.2.77',
        'd2:7a:39:06:05:df',
        down: 5000000,
        up: 2000000,
      ),
      d(
        'b',
        'Developer-B-ThinkPad',
        '192.168.2.78',
        'd2:09:22:23:62:1f',
        down: 3000000,
        up: 1000000,
      ),
      d(
        'c',
        'Developer-C-MacBook-Air',
        '192.168.2.79',
        '0e:f7:70:3f:8a:c1',
        down: 10000000,
        up: 3000000,
      ),
      d('d', 'Admin-iPhone', '192.168.2.80', 'be:51:91:51:82:05', ageDays: 90),
      d('e', 'Pixel-7', '192.168.2.81', '66:bc:7d:a6:7b:0a', ageDays: 4),
      d(
        'f',
        'Unknown',
        '192.168.2.83',
        '22:47:82:6a:27:a4',
        blocked: true,
        ageDays: 1,
      ),
      d(
        'g',
        'Design-iPad',
        '192.168.2.82',
        '46:e5:3e:2b:5a:10',
        online: false,
        lastSeenMin: 190,
      ),
      d(
        'h',
        'switchecae40',
        '192.168.2.76',
        '58:56:9f:ec:ae:40',
        online: false,
        lastSeenMin: 60 * 26,
        ageDays: 60,
      ),
    ]) {
      _devices[m.id] = _MockDevice(
        m,
        _rng.nextDouble() * 15e6,
        _rng.nextDouble() * 3e6,
      );
    }
  }

  final Random _rng;
  final Map<String, _MockDevice> _devices = {};
  final Map<String, List<int>> _todayBytes = {};
  StreamController<TrafficSnapshot>? _controller;
  Timer? _timer;

  @override
  bool get isMock => true;

  @override
  TrafficShaperService get shaper => this;

  @override
  Future<void> checkProtocol() async {}

  static const _noService = ServiceStatusModel(state: ServiceState.unavailable);

  @override
  Future<ServiceStatusModel> getServiceStatus() async => _noService;

  @override
  Future<ServiceStatusModel> installService() async =>
      throw StateError('The mock backend has no background service');

  @override
  Future<ServiceStatusModel> uninstallService({bool force = false}) async =>
      _noService;

  @override
  Future<void> openServiceSettings() async {}

  var _history = const HistoryStatus(
    available: true,
    recording: true,
    retentionDays: 90,
  );

  @override
  Future<HistoryStatus> getHistoryStatus() async => _history;

  @override
  Future<HistoryStatus> setHistoryRetention(int days) async => _history =
      HistoryStatus(available: true, recording: true, retentionDays: days);

  @override
  Future<HistoryStatus> clearHistory() async => _history;

  // ---- NetworkBackend ---------------------------------------------------

  @override
  Future<NetworkStatusModel> getNetworkStatus() async =>
      const NetworkStatusModel(
        internetAvailable: true,
        internetSharingEnabled: true,
        wifiInterfaceAvailable: true,
        ethernetInterfaceAvailable: true,
        trafficShapingAvailable: false, // nothing real behind the mock
        helperServiceRunning: false,
        upstreamInterface: 'en0',
        lanInterface: 'bridge100',
        subnet: '192.168.2.0/24',
        gateway: '192.168.2.1',
      );

  @override
  Future<List<NetworkInterfaceModel>> getNetworkInterfaces() async => const [
    NetworkInterfaceModel(
      name: 'en0',
      role: 'Upstream (Ethernet)',
      macAddress: 'd0:11:e5:8a:76:71',
      addresses: ['10.0.10.153'],
      isUp: true,
      bytesIn: 3320000000,
      bytesOut: 854600000,
    ),
    NetworkInterfaceModel(
      name: 'bridge100',
      role: 'Hotspot bridge',
      macAddress: 'd2:11:e5:a8:16:64',
      addresses: ['192.168.2.1', 'fd58:cef:d427:203d::1'],
      isUp: true,
      bytesIn: 80100000,
      bytesOut: 336400000,
    ),
    NetworkInterfaceModel(
      name: 'ap1',
      role: 'Wi-Fi access point',
      macAddress: '9a:d0:2a:c8:14:2d',
      isUp: true,
      bytesIn: 80100000,
      bytesOut: 168200000,
    ),
  ];

  @override
  Future<List<DeviceModel>> getDevices() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    return _devices.values.map((d) => d.model).toList();
  }

  @override
  Stream<TrafficSnapshot> trafficStream() {
    _controller ??= StreamController<TrafficSnapshot>.broadcast(
      onListen: () =>
          _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => _tick()),
      onCancel: () {
        _timer?.cancel();
        _timer = null;
      },
    );
    return _controller!.stream;
  }

  void _tick() {
    final now = DateTime.now();
    final stats = <DeviceTrafficStats>[];
    var totalDown = 0, totalUp = 0;
    for (final d in _devices.values) {
      final m = d.model;
      // Random walk with occasional bursts and idle periods.
      d.downDemand = (d.downDemand + (_rng.nextDouble() - 0.5) * 4e6).clamp(
        0,
        30e6,
      );
      d.upDemand = (d.upDemand + (_rng.nextDouble() - 0.5) * 1e6).clamp(0, 8e6);
      if (_rng.nextDouble() < 0.04) d.downDemand = _rng.nextDouble() * 30e6;
      if (_rng.nextDouble() < 0.03) d.downDemand = 0;

      var down = 0, up = 0;
      if (m.isConnected && !m.isBlocked) {
        final dl = m.effectiveDownloadLimitBps, ul = m.effectiveUploadLimitBps;
        down = dl > 0
            ? min(d.downDemand, dl * (0.92 + _rng.nextDouble() * 0.06)).round()
            : d.downDemand.round();
        up = ul > 0
            ? min(d.upDemand, ul * (0.92 + _rng.nextDouble() * 0.06)).round()
            : d.upDemand.round();
      }
      final t = _todayBytes.putIfAbsent(
        m.id,
        () => [_rng.nextInt(900000000), _rng.nextInt(150000000)],
      );
      t[0] += down ~/ 8;
      t[1] += up ~/ 8;
      d.model = m.copyWith(
        currentDownloadBps: down,
        currentUploadBps: up,
        totalDownloadedBytes: t[0],
        totalUploadedBytes: t[1],
        lastSeen: m.isConnected ? now : null,
      );
      totalDown += down;
      totalUp += up;
      stats.add(
        DeviceTrafficStats(
          deviceId: m.id,
          downloadBps: down,
          uploadBps: up,
          downloadedBytes: t[0],
          uploadedBytes: t[1],
          timestamp: now,
        ),
      );
    }
    _controller?.add(
      TrafficSnapshot(
        timestamp: now,
        devices: stats,
        totalDownloadBps: totalDown,
        totalUploadBps: totalUp,
      ),
    );
  }

  // Deterministic pseudo-history so charts are stable between runs.
  int _dayBytes(DateTime day, String deviceId, bool down) {
    final r = Random(
      day.year * 10000 +
          day.month * 100 +
          day.day +
          deviceId.hashCode +
          (down ? 1 : 2),
    );
    final weekend = day.weekday >= 6;
    final base = down ? 2.5e9 : 0.4e9;
    return (base * (weekend ? 0.3 : 1) * (0.3 + r.nextDouble() * 1.4)).round();
  }

  @override
  Future<List<DailyUsage>> getDailyUsage({
    required DateTime from,
    required DateTime to,
    String? deviceId,
  }) async {
    final ids = deviceId != null ? [deviceId] : _devices.keys.toList();
    final out = <DailyUsage>[];
    for (
      var day = DateTime(from.year, from.month, from.day);
      !day.isAfter(to);
      day = day.add(const Duration(days: 1))
    ) {
      var dn = 0, up = 0;
      for (final id in ids) {
        dn += _dayBytes(day, id, true);
        up += _dayBytes(day, id, false);
      }
      out.add(DailyUsage(day, dn, up));
    }
    return out;
  }

  @override
  Future<List<DeviceUsage>> getDeviceUsage({
    required DateTime from,
    required DateTime to,
  }) async {
    final out = <DeviceUsage>[];
    for (final d in _devices.values) {
      var dn = 0, up = 0;
      for (
        var day = DateTime(from.year, from.month, from.day);
        !day.isAfter(to);
        day = day.add(const Duration(days: 1))
      ) {
        dn += _dayBytes(day, d.model.id, true);
        up += _dayBytes(day, d.model.id, false);
      }
      out.add(DeviceUsage(d.model.id, d.model.displayName, dn, up));
    }
    out.sort((a, b) => b.totalBytes.compareTo(a.totalBytes));
    return out;
  }

  // ---- TrafficShaperService (simulated) ----------------------------------

  GlobalBudgetStatus _budget = GlobalBudgetStatus.none;
  List<ScheduleModel> _schedules = [...mockSchedules];

  @override
  Future<GlobalBudgetStatus> getGlobalBudget() async => _budget;

  @override
  Future<GlobalBudgetStatus> setGlobalBudget({
    required int downloadBps,
    required int uploadBps,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final active = downloadBps > 0 || uploadBps > 0;
    final online = _devices.values.where((d) => d.model.isConnected).length;
    _budget = GlobalBudgetStatus(
      downloadBps: downloadBps,
      uploadBps: uploadBps,
      active: active,
      allocatedDownloadBps: downloadBps,
      allocatedUploadBps: uploadBps,
      coveredClients: active ? online : 0,
      problems: active ? const ['Simulated: nothing is enforced.'] : const [],
    );
    return _budget;
  }

  @override
  Future<List<ScheduleModel>> getSchedules() async => _schedules;

  @override
  Future<List<ScheduleModel>> setSchedules(
    List<ScheduleModel> schedules,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    _schedules = [...schedules];
    return _schedules;
  }

  @override
  Future<bool> checkAvailability() async => true;

  @override
  Future<ShaperCapabilities> getCapabilities() async =>
      const ShaperCapabilities(
        backendName: 'Mock backend (simulated)',
        available: true,
        supportsDownloadLimit: true,
        supportsUploadLimit: true,
        supportsBlocking: true,
        supportsGlobalBudget: true,
        supportsScheduling: true,
        isSimulated: true,
        notes: [
          'No rules are installed. Limits only change the simulated traffic.',
          'Real enforcement: PF + dummynet via the privileged helper (run without --dart-define=BACKEND=mock).',
        ],
      );

  Future<PolicyResult> _mutate(
    String id,
    DeviceModel Function(DeviceModel) f,
  ) async {
    await Future<void>.delayed(Duration(milliseconds: 350 + _rng.nextInt(400)));
    final d = _devices[id];
    if (d == null) {
      return PolicyResult(
        success: false,
        verified: false,
        deviceId: id,
        errorCode: 'DEVICE_NOT_FOUND',
        errorMessage: 'Unknown device',
      );
    }
    d.model = f(d.model);
    return PolicyResult(
      success: true,
      verified: false,
      simulated: true,
      deviceId: id,
    );
  }

  @override
  Future<PolicyResult> applyDeviceLimit({
    required String deviceId,
    required int downloadLimitBps,
    required int uploadLimitBps,
  }) {
    if (downloadLimitBps < 0 || uploadLimitBps < 0) {
      return Future.value(
        PolicyResult(
          success: false,
          verified: false,
          deviceId: deviceId,
          errorCode: 'INVALID_LIMIT',
          errorMessage: 'Negative limit',
        ),
      );
    }
    return _mutate(
      deviceId,
      (m) => m.copyWith(
        downloadLimitBps: downloadLimitBps,
        uploadLimitBps: uploadLimitBps,
        limitEnabled: downloadLimitBps > 0 || uploadLimitBps > 0,
      ),
    );
  }

  @override
  Future<PolicyResult> removeDeviceLimit(String deviceId) =>
      _mutate(deviceId, (m) => m.copyWith(limitEnabled: false));

  @override
  Future<PolicyResult> blockDevice(String deviceId) =>
      _mutate(deviceId, (m) => m.copyWith(isBlocked: true));

  @override
  Future<PolicyResult> unblockDevice(String deviceId) =>
      _mutate(deviceId, (m) => m.copyWith(isBlocked: false));

  @override
  Future<void> restoreDefaults() async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    for (final d in _devices.values) {
      d.model = d.model.copyWith(isBlocked: false, limitEnabled: false);
    }
  }

  @override
  Future<List<DeviceTrafficStats>> getTrafficStats() async => const [];
}
