import 'package:get/get.dart';

import '../../../core/models/device_model.dart';
import '../../../core/models/traffic_models.dart';
import '../../../core/services/hotspot_service.dart';
import '../../../data/repositories/analytics_repository.dart';
import '../../shell/controllers/shell_controller.dart';

class DashboardController extends GetxController {
  final HotspotService svc = Get.find();
  final AnalyticsRepository _analytics = Get.find();
  final ShellController _shell = Get.find();

  final todayBytes = 0.obs;
  final monthBytes = 0.obs;

  /// False until the background service has recorded history.
  final hasHistory = false.obs;
  Worker? _usageWorker;
  var _lastLoad = DateTime.fromMillisecondsSinceEpoch(0);

  List<DeviceModel> get online =>
      svc.devices.where((d) => d.isConnected).toList()..sort(
        (a, b) => (b.currentDownloadBps + b.currentUploadBps).compareTo(
          a.currentDownloadBps + a.currentUploadBps,
        ),
      );
  int get limitedCount => svc.devices.where((d) => d.isLimited).length;
  int get blockedCount => svc.devices.where((d) => d.isBlocked).length;

  @override
  void onInit() {
    super.onInit();
    _loadUsage();
    // The helper writes history once a minute. Piggyback on the service's own
    // polling (device updates) instead of running another timer.
    _usageWorker = ever(svc.devices, (_) {
      if (DateTime.now().difference(_lastLoad) >= const Duration(minutes: 1)) {
        _loadUsage();
      }
    });
  }

  @override
  void onClose() {
    _usageWorker?.dispose();
    super.onClose();
  }

  Future<void> _loadUsage() async {
    _lastLoad = DateTime.now();
    final List<DailyUsage> today;
    try {
      today = await _analytics.daily(UsageRange.today);
    } catch (_) {
      return; // shown as "—"; the dashboard notice reports bridge errors
    }
    hasHistory.value = today.isNotEmpty;
    todayBytes.value = today.fold(0, (s, d) => s + d.totalBytes);
    final now = DateTime.now();
    final month = await _analytics.daily(UsageRange.last30Days);
    monthBytes.value = month
        .where((d) => d.day.month == now.month && d.day.year == now.year)
        .fold(0, (s, d) => s + d.totalBytes);
  }

  void openDevices() => _shell.go(AppSection.devices);
}
