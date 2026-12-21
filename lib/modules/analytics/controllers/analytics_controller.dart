import 'package:get/get.dart';

import '../../../core/models/traffic_models.dart';
import '../../../core/services/hotspot_service.dart';
import '../../../data/repositories/analytics_repository.dart';

class AnalyticsController extends GetxController {
  final HotspotService svc = Get.find();
  final AnalyticsRepository _repo = Get.find();

  final range = UsageRange.last7Days.obs;
  final deviceId = RxnString();
  final series = <DailyUsage>[].obs;
  final byDevice = <DeviceUsage>[].obs;
  final loading = false.obs;
  final status = HistoryStatus.none.obs;
  final error = RxnString();

  int get totalDown => series.fold(0, (s, d) => s + d.downloadedBytes);
  int get totalUp => series.fold(0, (s, d) => s + d.uploadedBytes);

  @override
  void onInit() {
    super.onInit();
    everAll([range, deviceId], (_) => load());
    load();
  }

  void selectDevice(String? id) => deviceId.value = id;

  Future<void> load() async {
    loading.value = true;
    try {
      final r = range.value;
      final id = deviceId.value;
      status.value = await _repo.status();
      final results = await Future.wait([
        r == UsageRange.monthly
            ? _repo.monthly(deviceId: id)
            : _repo.daily(r, deviceId: id),
        _repo.byDevice(r == UsageRange.monthly ? UsageRange.last30Days : r),
      ]);
      series.assignAll(results[0] as List<DailyUsage>);
      byDevice.assignAll(
        (results[1] as List<DeviceUsage>).map((u) {
          // Show the user's names rather than the backend's.
          final name = svc.byId(u.deviceId)?.displayName ?? u.name;
          return DeviceUsage(
            u.deviceId,
            name,
            u.downloadedBytes,
            u.uploadedBytes,
          );
        }),
      );
      error.value = null;
    } catch (e) {
      error.value = '$e';
    } finally {
      loading.value = false;
    }
  }
}
