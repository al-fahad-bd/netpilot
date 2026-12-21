import '../../core/models/traffic_models.dart';
import '../../core/services/network_backend.dart';

/// Historical usage. On the native backend this is SQLite written by the
/// background service (15-minute buckets) and read by the Swift bridge.
class AnalyticsRepository {
  AnalyticsRepository(this._backend);
  final NetworkBackend _backend;

  (DateTime, DateTime) bounds(UsageRange r, [DateTime? now]) {
    final n = now ?? DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    return switch (r) {
      UsageRange.today => (today, today),
      UsageRange.yesterday => (
        today.subtract(const Duration(days: 1)),
        today.subtract(const Duration(days: 1)),
      ),
      UsageRange.last7Days => (today.subtract(const Duration(days: 6)), today),
      UsageRange.last30Days => (
        today.subtract(const Duration(days: 29)),
        today,
      ),
      UsageRange.monthly => (DateTime(n.year, n.month - 5, 1), today),
    };
  }

  Future<List<DailyUsage>> daily(UsageRange r, {String? deviceId}) {
    final (from, to) = bounds(r);
    return _backend.getDailyUsage(from: from, to: to, deviceId: deviceId);
  }

  /// Daily rows rolled up per calendar month.
  Future<List<DailyUsage>> monthly({String? deviceId}) async {
    final rows = await daily(UsageRange.monthly, deviceId: deviceId);
    final byMonth = <DateTime, List<int>>{};
    for (final r in rows) {
      final k = DateTime(r.day.year, r.day.month);
      final acc = byMonth.putIfAbsent(k, () => [0, 0]);
      acc[0] += r.downloadedBytes;
      acc[1] += r.uploadedBytes;
    }
    final keys = byMonth.keys.toList()..sort();
    return [
      for (final k in keys) DailyUsage(k, byMonth[k]![0], byMonth[k]![1]),
    ];
  }

  Future<HistoryStatus> status() => _backend.getHistoryStatus();

  Future<HistoryStatus> setRetention(int days) =>
      _backend.setHistoryRetention(days);

  Future<HistoryStatus> clear() => _backend.clearHistory();

  Future<List<DeviceUsage>> byDevice(UsageRange r) {
    final (from, to) = bounds(r);
    return _backend.getDeviceUsage(from: from, to: to);
  }
}
