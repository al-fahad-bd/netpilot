class DeviceTrafficStats {
  final String deviceId;
  final int downloadBps;
  final int uploadBps;
  final int downloadedBytes;
  final int uploadedBytes;
  final DateTime timestamp;

  const DeviceTrafficStats({
    required this.deviceId,
    required this.downloadBps,
    required this.uploadBps,
    required this.downloadedBytes,
    required this.uploadedBytes,
    required this.timestamp,
  });
}

/// One tick of the live traffic stream (~1 s).
class TrafficSnapshot {
  final DateTime timestamp;
  final List<DeviceTrafficStats> devices;
  final int totalDownloadBps;
  final int totalUploadBps;

  /// False when only aggregate (interface) counters are available.
  final bool perDeviceAvailable;

  /// False when Internet Sharing is not running.
  final bool sharingActive;

  const TrafficSnapshot({
    required this.timestamp,
    required this.devices,
    required this.totalDownloadBps,
    required this.totalUploadBps,
    this.perDeviceAvailable = true,
    this.sharingActive = true,
  });
}

/// A point on the live throughput chart.
class TrafficSample {
  final DateTime time;
  final int downloadBps;
  final int uploadBps;

  const TrafficSample(this.time, this.downloadBps, this.uploadBps);
}

class DailyUsage {
  final DateTime day;
  final int downloadedBytes;
  final int uploadedBytes;

  const DailyUsage(this.day, this.downloadedBytes, this.uploadedBytes);
  int get totalBytes => downloadedBytes + uploadedBytes;
}

class DeviceUsage {
  final String deviceId;
  final String name;
  final int downloadedBytes;
  final int uploadedBytes;

  const DeviceUsage(
    this.deviceId,
    this.name,
    this.downloadedBytes,
    this.uploadedBytes,
  );
  int get totalBytes => downloadedBytes + uploadedBytes;
}

enum UsageRange {
  today('Today'),
  yesterday('Yesterday'),
  last7Days('7 days'),
  last30Days('30 days'),
  monthly('Monthly');

  final String label;
  const UsageRange(this.label);
}

/// State of the persistent traffic history (SQLite, written by the helper).
class HistoryStatus {
  /// A history database exists (the helper has recorded at some point).
  final bool available;

  /// The helper is running, so new traffic is being recorded now.
  final bool recording;
  final int retentionDays;
  final DateTime? oldest;
  final int sizeBytes;
  final String? error;

  const HistoryStatus({
    required this.available,
    required this.recording,
    this.retentionDays = 90,
    this.oldest,
    this.sizeBytes = 0,
    this.error,
  });

  static const none = HistoryStatus(available: false, recording: false);

  factory HistoryStatus.fromJson(Map<String, Object?> m) {
    final oldest = m['oldest'] as int?;
    return HistoryStatus(
      available: m['available'] == true,
      recording: m['recording'] == true,
      retentionDays: m['retentionDays'] as int? ?? 90,
      oldest: oldest == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(oldest),
      sizeBytes: m['sizeBytes'] as int? ?? 0,
      error: m['error'] as String?,
    );
  }
}

/// Analytics row id for traffic of devices that are not measured individually
/// (total hotspot traffic minus managed devices).
const otherDevicesId = '*other';
