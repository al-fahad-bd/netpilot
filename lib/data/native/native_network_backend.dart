import 'package:flutter/services.dart';

import '../../core/models/device_model.dart';
import '../../core/models/network_models.dart';
import '../../core/models/schedule_model.dart';
import '../../core/models/traffic_models.dart';
import '../../core/services/network_backend.dart';

/// Real backend: talks to macos/Runner/NetworkBridge.swift (protocol v3,
/// docs/protocol.md), which wraps the Swift HotspotCore library and the
/// privileged helper.
///
/// The app runs unprivileged. Discovery, status and aggregate traffic are always
/// live; policy changes and per-device rates need the helper, and come back as
/// HELPER_UNAVAILABLE / perDeviceAvailable=false without it.
class NativeNetworkBackend implements NetworkBackend, TrafficShaperService {
  NativeNetworkBackend({MethodChannel? methods, EventChannel? events})
    : _methods = methods ?? const MethodChannel(methodChannelName),
      _events = events ?? const EventChannel(eventChannelName);

  static const methodChannelName = 'com.machotspotmanager/network';
  static const eventChannelName = 'com.machotspotmanager/traffic';
  static const supportedProtocol = 3;

  final MethodChannel _methods;
  final EventChannel _events;
  Stream<TrafficSnapshot>? _stream;

  @override
  bool get isMock => false;

  @override
  TrafficShaperService get shaper => this;

  Future<T> _call<T>(String method, [Map<String, Object?>? args]) async {
    final r = await _methods.invokeMethod<T>(method, args);
    if (r == null) {
      throw PlatformException(
        code: 'INTERNAL',
        message: '$method returned nothing',
      );
    }
    return r;
  }

  @override
  Future<void> checkProtocol() async {
    final r = await _call<Map>('getProtocolVersion');
    final v = r['version'];
    if (v != supportedProtocol) {
      throw PlatformException(
        code: 'UNSUPPORTED_PROTOCOL',
        message: 'Native protocol v$v, app expects v$supportedProtocol',
      );
    }
  }

  // ---- NetworkBackend ----------------------------------------------------

  @override
  Future<NetworkStatusModel> getNetworkStatus() async {
    final m = (await _call<Map>('getNetworkStatus')).cast<String, Object?>();
    return NetworkStatusModel(
      internetAvailable: m['internetAvailable'] == true,
      internetSharingEnabled: m['internetSharingEnabled'] == true,
      wifiInterfaceAvailable: m['wifiInterfaceAvailable'] == true,
      ethernetInterfaceAvailable: m['ethernetInterfaceAvailable'] == true,
      trafficShapingAvailable: m['trafficShapingAvailable'] == true,
      helperServiceRunning: m['helperServiceRunning'] == true,
      upstreamInterface: m['upstreamInterface'] as String?,
      lanInterface: m['lanInterface'] as String?,
      subnet: m['subnet'] as String?,
      gateway: m['gateway'] as String?,
    );
  }

  @override
  Future<List<NetworkInterfaceModel>> getNetworkInterfaces() async {
    final list = await _call<List>('getNetworkInterfaces');
    return [
      for (final raw in list)
        () {
          final m = (raw as Map).cast<String, Object?>();
          return NetworkInterfaceModel(
            name: m['name'] as String,
            role: m['role'] as String? ?? 'Other',
            macAddress: m['macAddress'] as String?,
            addresses: (m['addresses'] as List?)?.cast<String>() ?? const [],
            isUp: m['isUp'] == true,
            bytesIn: m['bytesIn'] as int? ?? 0,
            bytesOut: m['bytesOut'] as int? ?? 0,
          );
        }(),
    ];
  }

  @override
  Future<ServiceStatusModel> getServiceStatus() async =>
      ServiceStatusModel.fromJson(
        (await _call<Map>('getServiceStatus')).cast<String, Object?>(),
      );

  @override
  Future<ServiceStatusModel> installService() async =>
      _service(() => _call<Map>('installService'));

  @override
  Future<ServiceStatusModel> uninstallService({bool force = false}) async =>
      _service(() => _call<Map>('uninstallService', {'force': force}));

  @override
  Future<void> openServiceSettings() =>
      _methods.invokeMethod<void>('openServiceSettings');

  Future<ServiceStatusModel> _service(Future<Map> Function() op) async {
    try {
      return ServiceStatusModel.fromJson((await op()).cast<String, Object?>());
    } on PlatformException catch (e) {
      throw StateError(_describe(e));
    }
  }

  @override
  Future<List<DeviceModel>> getDevices() async {
    final List list;
    try {
      list = await _call<List>('getConnectedDevices');
    } on PlatformException catch (e) {
      if (e.code == 'SHARING_INACTIVE') return const [];
      rethrow;
    }
    return [
      for (final raw in list)
        () {
          final m = (raw as Map).cast<String, dynamic>();
          final d = DeviceModel.fromJson(m);
          final expires = m['leaseExpires'] as int?;
          final verified = m['policyVerified'] == true;
          final problems = (m['policyProblems'] as List?)?.cast<String>() ?? [];
          // An idle stored policy (no limit, not blocked) is only usage tracking.
          final active =
              m['hasStoredPolicy'] == true &&
              (d.isLimited || d.isBlocked || d.scheduleActive);
          return d.copyWith(
            statsAvailable: false,
            policyState: !active
                ? PolicyState.none
                : verified
                ? PolicyState.verified
                : PolicyState.unverified,
            policyError: active && !verified && problems.isNotEmpty
                ? problems.join('; ')
                : null,
            lastSeen: d.isConnected
                ? DateTime.now()
                : (expires == null
                      ? null
                      // bootpd leases last 1 h; renewal happens before expiry.
                      : DateTime.fromMillisecondsSinceEpoch(expires)
                            .subtract(const Duration(hours: 1))),
          );
        }(),
    ];
  }

  @override
  Stream<TrafficSnapshot> trafficStream() {
    return _stream ??= _events.receiveBroadcastStream().map((raw) {
      final m = (raw as Map).cast<String, Object?>();
      final ts = DateTime.fromMillisecondsSinceEpoch(m['timestamp'] as int);
      return TrafficSnapshot(
        timestamp: ts,
        devices: [
          for (final raw in (m['devices'] as List?) ?? const [])
            () {
              final d = (raw as Map).cast<String, Object?>();
              return DeviceTrafficStats(
                deviceId: d['deviceId'] as String,
                downloadBps: d['downloadBps'] as int? ?? 0,
                uploadBps: d['uploadBps'] as int? ?? 0,
                downloadedBytes: d['downloadedBytes'] as int? ?? 0,
                uploadedBytes: d['uploadedBytes'] as int? ?? 0,
                timestamp: ts,
              );
            }(),
        ],
        totalDownloadBps: m['totalDownloadBps'] as int? ?? 0,
        totalUploadBps: m['totalUploadBps'] as int? ?? 0,
        perDeviceAvailable: m['perDeviceAvailable'] == true,
        sharingActive: m['sharingActive'] == true,
      );
    });
  }

  /// History lives in SQLite, written by the helper and read by the bridge.
  /// Days are local calendar days; an empty list means no history exists yet.
  @override
  Future<List<DailyUsage>> getDailyUsage({
    required DateTime from,
    required DateTime to,
    String? deviceId,
  }) async {
    final list = await _call<List>('getDailyUsage', {
      'from': from.millisecondsSinceEpoch,
      'to': to.millisecondsSinceEpoch,
      'deviceId': ?deviceId,
    });
    return [
      for (final raw in list)
        () {
          final m = (raw as Map).cast<String, Object?>();
          return DailyUsage(
            DateTime.fromMillisecondsSinceEpoch(m['day'] as int),
            m['downloadedBytes'] as int? ?? 0,
            m['uploadedBytes'] as int? ?? 0,
          );
        }(),
    ];
  }

  @override
  Future<List<DeviceUsage>> getDeviceUsage({
    required DateTime from,
    required DateTime to,
  }) async {
    final list = await _call<List>('getDeviceUsage', {
      'from': from.millisecondsSinceEpoch,
      'to': to.millisecondsSinceEpoch,
    });
    return [
      for (final raw in list)
        () {
          final m = (raw as Map).cast<String, Object?>();
          return DeviceUsage(
            m['deviceId'] as String,
            m['name'] as String? ?? '',
            m['downloadedBytes'] as int? ?? 0,
            m['uploadedBytes'] as int? ?? 0,
          );
        }(),
    ];
  }

  @override
  Future<HistoryStatus> getHistoryStatus() async => HistoryStatus.fromJson(
    (await _call<Map>('getHistoryStatus')).cast<String, Object?>(),
  );

  @override
  Future<HistoryStatus> setHistoryRetention(int days) =>
      _history('setHistoryRetention', {'days': days});

  @override
  Future<HistoryStatus> clearHistory() => _history('clearHistory');

  Future<HistoryStatus> _history(
    String method, [
    Map<String, Object?>? args,
  ]) async {
    try {
      return HistoryStatus.fromJson(
        (await _call<Map>(method, args)).cast<String, Object?>(),
      );
    } on PlatformException catch (e) {
      throw StateError(e.message ?? e.code);
    }
  }

  // ---- TrafficShaperService ---------------------------------------------

  @override
  Future<bool> checkAvailability() async => (await getCapabilities()).available;

  @override
  Future<ShaperCapabilities> getCapabilities() async {
    final m = (await _call<Map>('getShaperCapabilities'))
        .cast<String, Object?>();
    return ShaperCapabilities(
      backendName: m['backendName'] as String? ?? 'Native',
      available: m['available'] == true,
      supportsDownloadLimit: m['supportsDownloadLimit'] == true,
      supportsUploadLimit: m['supportsUploadLimit'] == true,
      supportsBlocking: m['supportsBlocking'] == true,
      supportsGlobalBudget: m['supportsGlobalBudget'] == true,
      supportsScheduling: m['supportsScheduling'] == true,
      isSimulated: m['isSimulated'] == true,
      notes: (m['notes'] as List?)?.cast<String>() ?? const [],
    );
  }

  Future<PolicyResult> _policy(
    String method,
    String deviceId, [
    Map<String, Object?> extra = const {},
  ]) async {
    try {
      final r = (await _call<Map>(method, {
        'deviceId': deviceId,
        ...extra,
      })).cast<String, Object?>();
      return PolicyResult(
        success: r['success'] == true,
        verified: r['verified'] == true,
        deviceId: deviceId,
        errorCode: r['errorCode'] as String?,
        errorMessage: r['errorMessage'] as String?,
      );
    } on PlatformException catch (e) {
      return PolicyResult(
        success: false,
        verified: false,
        deviceId: deviceId,
        errorCode: e.code,
        errorMessage: _describe(e),
      );
    } on MissingPluginException {
      return PolicyResult(
        success: false,
        verified: false,
        deviceId: deviceId,
        errorCode: 'NO_NATIVE_BRIDGE',
        errorMessage: 'Native bridge not registered',
      );
    }
  }

  static String _describe(PlatformException e) {
    final cmd = (e.details is Map) ? (e.details as Map)['command'] : null;
    return [e.message ?? e.code, if (cmd != null) 'Terminal: $cmd'].join(' ');
  }

  @override
  Future<PolicyResult> applyDeviceLimit({
    required String deviceId,
    required int downloadLimitBps,
    required int uploadLimitBps,
  }) => _policy('applyDeviceLimit', deviceId, {
    'downloadLimitBps': downloadLimitBps,
    'uploadLimitBps': uploadLimitBps,
  });

  @override
  Future<PolicyResult> removeDeviceLimit(String deviceId) =>
      _policy('removeDeviceLimit', deviceId);

  @override
  Future<PolicyResult> blockDevice(String deviceId) =>
      _policy('blockDevice', deviceId);

  @override
  Future<PolicyResult> unblockDevice(String deviceId) =>
      _policy('unblockDevice', deviceId);

  @override
  Future<void> restoreDefaults() async {
    try {
      await _methods.invokeMethod<void>('restoreDefaults');
    } on PlatformException catch (e) {
      throw StateError(_describe(e));
    }
  }

  @override
  Future<List<DeviceTrafficStats>> getTrafficStats() async => const [];

  @override
  Future<GlobalBudgetStatus> getGlobalBudget() async =>
      GlobalBudgetStatus.fromJson(
        (await _call<Map>('getGlobalBudget')).cast<String, Object?>(),
      );

  @override
  Future<GlobalBudgetStatus> setGlobalBudget({
    required int downloadBps,
    required int uploadBps,
  }) async {
    try {
      return GlobalBudgetStatus.fromJson(
        (await _call<Map>('setGlobalBudget', {
          'downloadBps': downloadBps,
          'uploadBps': uploadBps,
        })).cast<String, Object?>(),
      );
    } on PlatformException catch (e) {
      throw StateError(_describe(e));
    }
  }

  @override
  Future<List<ScheduleModel>> getSchedules() async =>
      _schedules(await _call<List>('getSchedules'));

  @override
  Future<List<ScheduleModel>> setSchedules(
    List<ScheduleModel> schedules,
  ) async {
    try {
      return _schedules(
        await _call<List>('setSchedules', {
          'schedules': [for (final s in schedules) s.toJson()],
        }),
      );
    } on PlatformException catch (e) {
      throw StateError(_describe(e));
    }
  }

  static List<ScheduleModel> _schedules(List list) => [
    for (final raw in list)
      ScheduleModel.fromJson((raw as Map).cast<String, Object?>()),
  ];
}
