class NetworkStatusModel {
  final bool internetAvailable;
  final bool internetSharingEnabled;
  final bool wifiInterfaceAvailable;
  final bool ethernetInterfaceAvailable;
  final bool trafficShapingAvailable;
  final bool helperServiceRunning;
  final String? upstreamInterface;
  final String? lanInterface;
  final String? subnet;
  final String? gateway;

  const NetworkStatusModel({
    this.internetAvailable = false,
    this.internetSharingEnabled = false,
    this.wifiInterfaceAvailable = false,
    this.ethernetInterfaceAvailable = false,
    this.trafficShapingAvailable = false,
    this.helperServiceRunning = false,
    this.upstreamInterface,
    this.lanInterface,
    this.subnet,
    this.gateway,
  });

  static const unknown = NetworkStatusModel();
}

class NetworkInterfaceModel {
  final String name;
  final String role; // "Upstream", "Hotspot bridge", "Wi-Fi AP", "Other"
  final String? macAddress;
  final List<String> addresses;
  final bool isUp;
  final int bytesIn;
  final int bytesOut;

  const NetworkInterfaceModel({
    required this.name,
    required this.role,
    this.macAddress,
    this.addresses = const [],
    this.isUp = false,
    this.bytesIn = 0,
    this.bytesOut = 0,
  });
}

/// What the active traffic-shaping backend can really do. Screens disable or
/// annotate features the backend cannot enforce instead of faking them.
class ShaperCapabilities {
  final String backendName;
  final bool available;
  final bool supportsDownloadLimit;
  final bool supportsUploadLimit;
  final bool supportsBlocking;
  final bool supportsGlobalBudget;
  final bool supportsScheduling;

  /// True for the mock backend: accepted policies are not enforced anywhere.
  final bool isSimulated;
  final List<String> notes;

  const ShaperCapabilities({
    required this.backendName,
    required this.available,
    this.supportsDownloadLimit = false,
    this.supportsUploadLimit = false,
    this.supportsBlocking = false,
    this.supportsGlobalBudget = false,
    this.supportsScheduling = false,
    this.isSimulated = false,
    this.notes = const [],
  });
}

/// Overall cap shared by every hotspot client, and how it is being enforced.
/// The background service splits it into per-device pipe shares (dummynet
/// cannot nest pipes) whose sum never exceeds it.
class GlobalBudgetStatus {
  /// 0 = no cap in that direction.
  final int downloadBps;
  final int uploadBps;
  final bool active;

  /// True when every present client is covered and every share verified.
  final bool enforced;
  final int allocatedDownloadBps;
  final int allocatedUploadBps;
  final int coveredClients;
  final int uncoveredClients;
  final List<String> problems;

  const GlobalBudgetStatus({
    this.downloadBps = 0,
    this.uploadBps = 0,
    this.active = false,
    this.enforced = false,
    this.allocatedDownloadBps = 0,
    this.allocatedUploadBps = 0,
    this.coveredClients = 0,
    this.uncoveredClients = 0,
    this.problems = const [],
  });

  static const none = GlobalBudgetStatus();

  factory GlobalBudgetStatus.fromJson(Map<String, Object?> m) =>
      GlobalBudgetStatus(
        downloadBps: m['downloadBps'] as int? ?? 0,
        uploadBps: m['uploadBps'] as int? ?? 0,
        active: m['active'] == true,
        enforced: m['enforced'] == true,
        allocatedDownloadBps: m['allocatedDownloadBps'] as int? ?? 0,
        allocatedUploadBps: m['allocatedUploadBps'] as int? ?? 0,
        coveredClients: m['coveredClients'] as int? ?? 0,
        uncoveredClients: m['uncoveredClients'] as int? ?? 0,
        problems: (m['problems'] as List?)?.cast<String>() ?? const [],
      );
}

class BandwidthPolicyModel {
  final String deviceId;
  final int downloadLimitBps;
  final int uploadLimitBps;
  final bool isEnabled;
  final DateTime updatedAt;

  const BandwidthPolicyModel({
    required this.deviceId,
    required this.downloadLimitBps,
    required this.uploadLimitBps,
    required this.isEnabled,
    required this.updatedAt,
  });
}

/// Result of a native policy operation. [verified] is only true when the
/// backend confirmed the policy is active in the kernel.
class PolicyResult {
  final bool success;
  final bool verified;
  final bool simulated;
  final String deviceId;
  final String? errorCode;
  final String? errorMessage;

  const PolicyResult({
    required this.success,
    required this.verified,
    required this.deviceId,
    this.simulated = false,
    this.errorCode,
    this.errorMessage,
  });
}

/// SMAppService registration state of the privileged helper (launchd daemon).
enum ServiceState {
  notRegistered,
  requiresApproval,
  enabled,
  notFound,

  /// The backend has no helper at all (mock).
  unavailable;

  static ServiceState parse(Object? s) =>
      values.firstWhere((v) => v.name == s, orElse: () => notFound);
}

class ServiceStatusModel {
  final ServiceState state;

  /// True only when the helper answered over XPC just now.
  final bool running;

  /// The helper binary is inside the app bundle (false for broken builds).
  final bool embedded;

  /// The app is signed with a developer team. Ad-hoc builds are refused by
  /// macOS when launching the helper after a rebuild (launch constraint).
  final bool teamSigned;
  final String? version;
  final int? pid;
  final DateTime? startedAt;
  final int managedDevices;

  /// Why an enabled helper is not answering.
  final String? error;

  /// Last failure of the helper's own background re-apply loop.
  final String? lastError;

  const ServiceStatusModel({
    required this.state,
    this.running = false,
    this.embedded = true,
    this.teamSigned = true,
    this.version,
    this.pid,
    this.startedAt,
    this.managedDevices = 0,
    this.error,
    this.lastError,
  });

  static const unknown = ServiceStatusModel(state: ServiceState.notFound);

  factory ServiceStatusModel.fromJson(Map<String, Object?> m) {
    final started = m['startedAt'] as int?;
    return ServiceStatusModel(
      state: ServiceState.parse(m['state']),
      running: m['running'] == true,
      embedded: m['embedded'] != false,
      teamSigned: m['teamSigned'] != false,
      version: m['version'] as String?,
      pid: m['pid'] as int?,
      startedAt: started == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(started),
      managedDevices: m['managedDevices'] as int? ?? 0,
      error: m['error'] as String?,
      lastError: m['lastError'] as String?,
    );
  }

  bool get installed => state == ServiceState.enabled;

  String get label => running
      ? 'Running'
      : switch (state) {
          ServiceState.enabled => 'Not responding',
          ServiceState.requiresApproval => 'Needs approval',
          ServiceState.notRegistered ||
          ServiceState.notFound => 'Not installed',
          ServiceState.unavailable => 'Not available (mock)',
        };
}
