/// Lifecycle of a device policy. The UI must never show "applied" unless the
/// backend reports [verified]; see docs/networking.md §3.7.
enum PolicyState {
  /// No limits and not blocked.
  none,

  /// Desired state saved, waiting for the backend.
  pending,

  /// Backend confirmed the kernel state matches.
  verified,

  /// Backend tried and failed, or verification found a mismatch.
  failed,

  /// Accepted by a simulated (mock) backend. Nothing was enforced.
  simulated,

  /// A desired policy exists (e.g. set with `sudo hotspotctl`) but the app
  /// cannot confirm the kernel state yet (needs the privileged helper).
  unverified,
}

class DeviceModel {
  final String id;
  final String? name;
  final String? hostname;
  final String? ipAddress;
  final List<String> ipv6Addresses;
  final String? macAddress;

  final bool isConnected;
  final bool isBlocked;
  final bool isTrusted;
  final bool limitEnabled;

  /// 0 = unlimited. Bits per second (1 Mbps = 1,000,000).
  final int downloadLimitBps;
  final int uploadLimitBps;

  final int currentDownloadBps;
  final int currentUploadBps;

  final int totalDownloadedBytes;
  final int totalUploadedBytes;

  final DateTime? firstSeen;
  final DateTime? lastSeen;

  final PolicyState policyState;

  /// False when the backend cannot measure per-device rates (no helper yet).
  final bool statsAvailable;
  final String? policyError;

  /// A schedule is in effect now. It replaces the manual limit while active.
  final bool scheduleActive;
  final bool scheduleBlocked;
  final int scheduleDownloadBps;
  final int scheduleUploadBps;

  /// Current share of the global budget (null = no budget in that direction).
  final int? budgetDownloadBps;
  final int? budgetUploadBps;

  const DeviceModel({
    required this.id,
    this.name,
    this.hostname,
    this.ipAddress,
    this.ipv6Addresses = const [],
    this.macAddress,
    this.isConnected = false,
    this.isBlocked = false,
    this.isTrusted = false,
    this.limitEnabled = false,
    this.downloadLimitBps = 0,
    this.uploadLimitBps = 0,
    this.currentDownloadBps = 0,
    this.currentUploadBps = 0,
    this.totalDownloadedBytes = 0,
    this.totalUploadedBytes = 0,
    this.firstSeen,
    this.lastSeen,
    this.policyState = PolicyState.none,
    this.policyError,
    this.statsAvailable = true,
    this.scheduleActive = false,
    this.scheduleBlocked = false,
    this.scheduleDownloadBps = 0,
    this.scheduleUploadBps = 0,
    this.budgetDownloadBps,
    this.budgetUploadBps,
  });

  String get displayName => name ?? hostname ?? macAddress ?? id;

  /// Locally administered bit set: a randomized "Private Wi-Fi Address".
  bool get hasRandomizedMac {
    final first = macAddress?.split(':').first;
    if (first == null) return false;
    final v = int.tryParse(first, radix: 16);
    return v != null && (v & 0x02) != 0;
  }

  bool get isLimited =>
      limitEnabled && (downloadLimitBps > 0 || uploadLimitBps > 0);

  int get effectiveDownloadLimitBps => limitEnabled ? downloadLimitBps : 0;
  int get effectiveUploadLimitBps => limitEnabled ? uploadLimitBps : 0;

  DeviceModel copyWith({
    String? name,
    String? hostname,
    String? ipAddress,
    List<String>? ipv6Addresses,
    bool? isConnected,
    bool? isBlocked,
    bool? isTrusted,
    bool? limitEnabled,
    int? downloadLimitBps,
    int? uploadLimitBps,
    int? currentDownloadBps,
    int? currentUploadBps,
    int? totalDownloadedBytes,
    int? totalUploadedBytes,
    DateTime? lastSeen,
    PolicyState? policyState,
    String? policyError,
    bool clearPolicyError = false,
    bool clearName = false,
    bool? statsAvailable,
  }) {
    return DeviceModel(
      id: id,
      name: clearName ? null : (name ?? this.name),
      hostname: hostname ?? this.hostname,
      ipAddress: ipAddress ?? this.ipAddress,
      ipv6Addresses: ipv6Addresses ?? this.ipv6Addresses,
      macAddress: macAddress,
      isConnected: isConnected ?? this.isConnected,
      isBlocked: isBlocked ?? this.isBlocked,
      isTrusted: isTrusted ?? this.isTrusted,
      limitEnabled: limitEnabled ?? this.limitEnabled,
      downloadLimitBps: downloadLimitBps ?? this.downloadLimitBps,
      uploadLimitBps: uploadLimitBps ?? this.uploadLimitBps,
      currentDownloadBps: currentDownloadBps ?? this.currentDownloadBps,
      currentUploadBps: currentUploadBps ?? this.currentUploadBps,
      totalDownloadedBytes: totalDownloadedBytes ?? this.totalDownloadedBytes,
      totalUploadedBytes: totalUploadedBytes ?? this.totalUploadedBytes,
      firstSeen: firstSeen,
      lastSeen: lastSeen ?? this.lastSeen,
      policyState: policyState ?? this.policyState,
      policyError: clearPolicyError ? null : (policyError ?? this.policyError),
      statsAvailable: statsAvailable ?? this.statsAvailable,
      scheduleActive: scheduleActive,
      scheduleBlocked: scheduleBlocked,
      scheduleDownloadBps: scheduleDownloadBps,
      scheduleUploadBps: scheduleUploadBps,
      budgetDownloadBps: budgetDownloadBps,
      budgetUploadBps: budgetUploadBps,
    );
  }

  /// Matches the native protocol's device object (docs: PRD §9).
  factory DeviceModel.fromJson(Map<String, dynamic> j) => DeviceModel(
    id: j['id'] as String,
    name: j['name'] as String?,
    hostname: j['hostname'] as String?,
    ipAddress: j['ipAddress'] as String?,
    ipv6Addresses: (j['ipv6'] as List?)?.cast<String>() ?? const [],
    macAddress: j['macAddress'] as String?,
    isConnected: j['isConnected'] as bool? ?? false,
    isBlocked: j['isBlocked'] as bool? ?? false,
    downloadLimitBps: j['downloadLimitBps'] as int? ?? 0,
    uploadLimitBps: j['uploadLimitBps'] as int? ?? 0,
    limitEnabled:
        j['limitEnabled'] as bool? ??
        ((j['downloadLimitBps'] as int? ?? 0) > 0 ||
            (j['uploadLimitBps'] as int? ?? 0) > 0),
    currentDownloadBps: j['currentDownloadBps'] as int? ?? 0,
    currentUploadBps: j['currentUploadBps'] as int? ?? 0,
    scheduleActive: j['scheduleActive'] as bool? ?? false,
    scheduleBlocked: j['scheduleBlocked'] as bool? ?? false,
    scheduleDownloadBps: j['scheduleDownloadBps'] as int? ?? 0,
    scheduleUploadBps: j['scheduleUploadBps'] as int? ?? 0,
    budgetDownloadBps: j['budgetDownloadBps'] as int?,
    budgetUploadBps: j['budgetUploadBps'] as int?,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'hostname': hostname,
    'ipAddress': ipAddress,
    'ipv6': ipv6Addresses,
    'macAddress': macAddress,
    'isConnected': isConnected,
    'isBlocked': isBlocked,
    'downloadLimitBps': downloadLimitBps,
    'uploadLimitBps': uploadLimitBps,
    'currentDownloadBps': currentDownloadBps,
    'currentUploadBps': currentUploadBps,
  };
}
