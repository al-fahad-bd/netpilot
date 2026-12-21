import '../models/device_model.dart';
import '../models/network_models.dart';
import '../models/schedule_model.dart';
import '../models/traffic_models.dart';

/// Traffic-shaping backend contract (PRD §2.3). Implementations:
///  - MockNetworkBackend (lib/data/mock): simulated, for UI development only.
///  - NativeNetworkBackend: MethodChannel/EventChannel to the Swift HotspotCore,
///    and through it (XPC) the privileged helper that enforces policies.
///
/// Limits are integer bits per second. 0 means unlimited.
abstract class TrafficShaperService {
  Future<bool> checkAvailability();

  Future<ShaperCapabilities> getCapabilities();

  Future<PolicyResult> applyDeviceLimit({
    required String deviceId,
    required int downloadLimitBps,
    required int uploadLimitBps,
  });

  Future<PolicyResult> removeDeviceLimit(String deviceId);

  Future<PolicyResult> blockDevice(String deviceId);

  Future<PolicyResult> unblockDevice(String deviceId);

  /// Removes only application-owned rules (anchor, tables, pipes, pf token).
  Future<void> restoreDefaults();

  Future<List<DeviceTrafficStats>> getTrafficStats();

  /// Overall cap shared by all clients, enforced by the background service.
  Future<GlobalBudgetStatus> getGlobalBudget();

  /// 0 in a direction removes the cap there; 0/0 turns the budget off.
  Future<GlobalBudgetStatus> setGlobalBudget({
    required int downloadBps,
    required int uploadBps,
  });

  /// Time-based rules, run by the background service (not Flutter timers).
  Future<List<ScheduleModel>> getSchedules();

  /// Replaces the whole list atomically and returns what was stored.
  Future<List<ScheduleModel>> setSchedules(List<ScheduleModel> schedules);
}

/// Everything the UI needs from the native side.
abstract class NetworkBackend {
  /// True for the mock. The UI shows a persistent "Mock data" marker when set.
  bool get isMock;

  TrafficShaperService get shaper;

  /// Fails if the native side speaks an incompatible protocol version.
  Future<void> checkProtocol();

  Future<NetworkStatusModel> getNetworkStatus();

  Future<List<NetworkInterfaceModel>> getNetworkInterfaces();

  /// Privileged helper (SMAppService launchd daemon) lifecycle.
  Future<ServiceStatusModel> getServiceStatus();

  /// Registers the helper. Usually returns [ServiceState.requiresApproval] the
  /// first time and opens System Settings for the user to approve it.
  Future<ServiceStatusModel> installService();

  /// Removes the app's kernel rules through the helper, then unregisters it.
  /// [force] unregisters even when the rules could not be removed first.
  Future<ServiceStatusModel> uninstallService({bool force = false});

  Future<void> openServiceSettings();

  Future<List<DeviceModel>> getDevices();

  /// Live per-device and total rates, about once per second.
  Stream<TrafficSnapshot> trafficStream();

  Future<List<DailyUsage>> getDailyUsage({
    required DateTime from,
    required DateTime to,
    String? deviceId,
  });

  Future<List<DeviceUsage>> getDeviceUsage({
    required DateTime from,
    required DateTime to,
  });

  /// Persistent history recorded by the background service.
  Future<HistoryStatus> getHistoryStatus();

  /// 7–3650 days. Needs the background service; prunes immediately.
  Future<HistoryStatus> setHistoryRetention(int days);

  Future<HistoryStatus> clearHistory();
}
