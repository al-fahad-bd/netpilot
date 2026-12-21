import 'dart:async';

import 'package:get/get.dart';

import '../models/device_model.dart';
import '../models/network_models.dart';
import '../models/traffic_models.dart';
import 'network_backend.dart';

/// App-wide state for devices, live traffic and policy operations.
/// Controllers read from here; only this class talks to the backend for
/// device/policy work, so swapping mock -> native backend touches nothing else.
class HotspotService extends GetxService {
  HotspotService(this.backend);

  final NetworkBackend backend;

  final devices = <DeviceModel>[].obs;
  final status = NetworkStatusModel.unknown.obs;
  final capabilities = Rxn<ShaperCapabilities>();
  final service = ServiceStatusModel.unknown.obs;
  final interfaces = <NetworkInterfaceModel>[].obs;
  final totalDownloadBps = 0.obs;
  final totalUploadBps = 0.obs;
  final history = <TrafficSample>[].obs;
  final loading = true.obs;
  final lastError = RxnString();

  static const historyLength = 120; // 2 minutes at 1 Hz

  /// App-side metadata (names, trusted). In memory for now; not yet persisted.
  final Map<String, String> _names = {};
  final Set<String> _trusted = {};
  final Map<String, PolicyState> _policyStates = {};
  final Map<String, String> _policyErrors = {};

  StreamSubscription<TrafficSnapshot>? _sub;
  Timer? _poll;
  bool _refreshing = false;

  /// How often devices / status are re-discovered (IP changes, joins, leaves,
  /// Internet Sharing toggled). Live rates come from the stream instead.
  static const pollInterval = Duration(seconds: 5);

  bool get isMock => backend.isMock;

  Future<HotspotService> init() async {
    try {
      await backend.checkProtocol();
    } catch (e) {
      lastError.value = 'Native bridge: $e';
      loading.value = false;
      return this; // do not poll an incompatible backend
    }
    await refresh();
    _sub = backend.trafficStream().listen(
      _onSnapshot,
      onError: (Object e) => lastError.value = 'Traffic stream: $e',
    );
    _poll = Timer.periodic(pollInterval, (_) => refresh());
    return this;
  }

  Future<void> refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final results = await Future.wait([
        backend.getNetworkStatus(),
        backend.shaper.getCapabilities(),
        backend.getNetworkInterfaces(),
        backend.getDevices(),
        backend.getServiceStatus(),
      ]);
      status.value = results[0] as NetworkStatusModel;
      capabilities.value = results[1] as ShaperCapabilities;
      interfaces.assignAll(results[2] as List<NetworkInterfaceModel>);
      service.value = results[4] as ServiceStatusModel;
      // Keep live fields (rates, totals) from the stream across re-discovery.
      final previous = {for (final d in devices) d.id: d};
      devices.assignAll(
        (results[3] as List<DeviceModel>).map((d) {
          final p = previous[d.id];
          final merged = p == null
              ? d
              : d.copyWith(
                  statsAvailable: p.statsAvailable,
                  currentDownloadBps: p.currentDownloadBps,
                  currentUploadBps: p.currentUploadBps,
                  totalDownloadedBytes: d.totalDownloadedBytes == 0
                      ? p.totalDownloadedBytes
                      : null,
                  totalUploadedBytes: d.totalUploadedBytes == 0
                      ? p.totalUploadedBytes
                      : null,
                );
          return _decorate(merged);
        }),
      );
      lastError.value = null;
    } catch (e) {
      lastError.value = '$e';
    } finally {
      loading.value = false;
      _refreshing = false;
    }
  }

  DeviceModel _decorate(DeviceModel d) {
    // Precedence: an operation in flight or just failed (shown until the next
    // one) > the backend's live kernel verification > the outcome of our last
    // operation (mock) > "unverified". A policy is never assumed to be active.
    final local = _policyStates[d.id];
    final PolicyState state;
    if (local == PolicyState.pending || local == PolicyState.failed) {
      state = local!;
    } else if (d.policyState != PolicyState.none) {
      state = d.policyState;
    } else if (local != null) {
      state = local;
    } else if (d.isBlocked || d.isLimited) {
      state = capabilities.value?.isSimulated ?? false
          ? PolicyState.simulated
          : PolicyState.unverified;
    } else {
      state = PolicyState.none;
    }
    final transient =
        local == PolicyState.pending || local == PolicyState.failed;
    return d.copyWith(
      name: _names[d.id],
      isTrusted: _trusted.contains(d.id),
      policyState: state,
      policyError: transient ? _policyErrors[d.id] : null,
    );
  }

  void _onSnapshot(TrafficSnapshot s) {
    final byId = {for (final st in s.devices) st.deviceId: st};
    devices.value = devices.map((d) {
      if (!s.perDeviceAvailable) {
        return d.statsAvailable ? d.copyWith(statsAvailable: false) : d;
      }
      final st = byId[d.id];
      // Per-device counters exist only for devices the helper manages.
      if (st == null) {
        return d.statsAvailable ? d.copyWith(statsAvailable: false) : d;
      }
      return d.copyWith(
        statsAvailable: true,
        currentDownloadBps: st.downloadBps,
        currentUploadBps: st.uploadBps,
        totalDownloadedBytes: st.downloadedBytes,
        totalUploadedBytes: st.uploadedBytes,
        lastSeen: d.isConnected ? s.timestamp : null,
      );
    }).toList();
    totalDownloadBps.value = s.totalDownloadBps;
    totalUploadBps.value = s.totalUploadBps;
    history.add(
      TrafficSample(s.timestamp, s.totalDownloadBps, s.totalUploadBps),
    );
    if (history.length > historyLength) {
      history.removeRange(0, history.length - historyLength);
    }
  }

  DeviceModel? byId(String id) => devices.firstWhereOrNull((d) => d.id == id);

  void _update(String id, DeviceModel Function(DeviceModel) f) {
    final i = devices.indexWhere((d) => d.id == id);
    if (i >= 0) devices[i] = f(devices[i]);
  }

  // ---- Metadata ----------------------------------------------------------

  void rename(String id, String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      _names.remove(id);
    } else {
      _names[id] = trimmed;
    }
    _update(
      id,
      (d) => trimmed.isEmpty
          ? d.copyWith(clearName: true)
          : d.copyWith(name: trimmed),
    );
  }

  /// Trusted is a label only. It never bypasses limits on its own (PRD §4.3).
  void setTrusted(String id, bool trusted) {
    trusted ? _trusted.add(id) : _trusted.remove(id);
    _update(id, (d) => d.copyWith(isTrusted: trusted));
  }

  // ---- Policy operations -------------------------------------------------

  Future<PolicyResult> applyLimits(
    String id, {
    required int downloadBps,
    required int uploadBps,
  }) {
    _update(
      id,
      (d) => d.copyWith(
        downloadLimitBps: downloadBps,
        uploadLimitBps: uploadBps,
        limitEnabled: downloadBps > 0 || uploadBps > 0,
      ),
    );
    return _run(
      id,
      () => backend.shaper.applyDeviceLimit(
        deviceId: id,
        downloadLimitBps: downloadBps,
        uploadLimitBps: uploadBps,
      ),
    );
  }

  Future<PolicyResult> removeLimits(String id) {
    _update(id, (d) => d.copyWith(limitEnabled: false));
    return _run(id, () => backend.shaper.removeDeviceLimit(id));
  }

  Future<PolicyResult> setBlocked(String id, bool blocked) {
    _update(id, (d) => d.copyWith(isBlocked: blocked));
    return _run(
      id,
      () => blocked
          ? backend.shaper.blockDevice(id)
          : backend.shaper.unblockDevice(id),
    );
  }

  // ---- Background service -------------------------------------------------

  Future<ServiceStatusModel> installService() async {
    final s = await backend.installService();
    service.value = s;
    await refresh();
    return s;
  }

  Future<ServiceStatusModel> uninstallService({bool force = false}) async {
    final s = await backend.uninstallService(force: force);
    service.value = s;
    _policyStates.clear();
    _policyErrors.clear();
    await refresh();
    return s;
  }

  Future<void> openServiceSettings() => backend.openServiceSettings();

  Future<void> restoreDefaults() async {
    await backend.shaper.restoreDefaults();
    _policyStates.clear();
    _policyErrors.clear();
    await refresh();
  }

  /// Desired -> pending -> verified | simulated | failed. Never reports success
  /// unless the backend says so.
  Future<PolicyResult> _run(
    String id,
    Future<PolicyResult> Function() op,
  ) async {
    _setPolicy(id, PolicyState.pending, null);
    PolicyResult r;
    try {
      r = await op();
    } catch (e) {
      r = PolicyResult(
        success: false,
        verified: false,
        deviceId: id,
        errorCode: 'EXCEPTION',
        errorMessage: '$e',
      );
    }
    if (!r.success) {
      // Undo the optimistic UI change: show what the backend really has.
      _setPolicy(id, PolicyState.failed, r.errorMessage);
      await refresh();
      return r;
    }
    final d = byId(id);
    final idle = d != null && !d.isBlocked && !d.isLimited;
    final state = !r.success
        ? PolicyState.failed
        : r.verified
        ? (idle ? PolicyState.none : PolicyState.verified)
        : r.simulated
        ? (idle ? PolicyState.none : PolicyState.simulated)
        // Applied, but the kernel does not (yet) match: say so, with the reason.
        : PolicyState.unverified;
    _setPolicy(
      id,
      state,
      r.verified || r.simulated
          ? null
          : (r.errorMessage ?? 'Not verified by backend'),
    );
    return r;
  }

  void _setPolicy(String id, PolicyState s, String? error) {
    _policyStates[id] = s;
    error == null ? _policyErrors.remove(id) : _policyErrors[id] = error;
    _update(
      id,
      (d) => d.copyWith(
        policyState: s,
        policyError: error,
        clearPolicyError: error == null,
      ),
    );
  }

  @override
  void onClose() {
    _sub?.cancel();
    _poll?.cancel();
    super.onClose();
  }
}
