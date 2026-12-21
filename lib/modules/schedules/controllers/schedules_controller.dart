import 'package:get/get.dart';

import '../../../core/models/schedule_model.dart';
import '../../../core/services/hotspot_service.dart';
import '../../../core/utils/feedback.dart';

/// Schedule editing. Rules are stored by the background service and evaluated
/// there in local time (PRD §5.2), so they run while the app is closed and
/// after a restart. No Flutter timers enforce anything; following the
/// service's device poll only refreshes the "Active now" markers.
class SchedulesController extends GetxController {
  final HotspotService svc = Get.find();
  final schedules = <ScheduleModel>[].obs;
  final saving = false.obs;
  DateTime _lastLoad = DateTime.now();

  bool get enforcementAvailable =>
      svc.capabilities.value?.supportsScheduling ?? false;

  bool get simulated => svc.capabilities.value?.isSimulated ?? false;

  @override
  void onInit() {
    super.onInit();
    load();
    // Follow the service's updates (the live stream fires every second, so
    // throttle): new shares, clients, problems, "Active now" markers.
    ever(svc.devices, (_) {
      final now = DateTime.now();
      if (now.difference(_lastLoad) < const Duration(seconds: 4)) return;
      _lastLoad = now;
      load();
    });
  }

  Future<void> load() async {
    if (saving.value) return;
    try {
      schedules.assignAll(await svc.backend.shaper.getSchedules());
    } catch (_) {
      // Keep what we have; the service status explains why.
    }
  }

  String deviceName(String id) => svc.byId(id)?.displayName ?? 'Unknown device';

  Future<void> toggle(ScheduleModel s) => _commit([
    for (final x in schedules)
      x.id == s.id ? x.copyWith(enabled: !x.enabled) : x,
  ], s.enabled ? 'Schedule paused' : 'Schedule enabled');

  Future<void> remove(ScheduleModel s) => _commit([
    for (final x in schedules)
      if (x.id != s.id) x,
  ], 'Schedule deleted');

  Future<void> save(ScheduleModel s) {
    final exists = schedules.any((x) => x.id == s.id);
    return _commit(
      exists
          ? [for (final x in schedules) x.id == s.id ? s : x]
          : [...schedules, s],
      exists ? 'Schedule updated' : 'Schedule created',
    );
  }

  /// Optimistic update, replaced by what the service stored, reverted on failure.
  Future<void> _commit(List<ScheduleModel> next, String done) async {
    final previous = schedules.toList();
    schedules.assignAll(next);
    saving.value = true;
    try {
      schedules.assignAll(await svc.backend.shaper.setSchedules(next));
      showToast(
        simulated ? '$done (simulated only, nothing enforced)' : done,
        kind: simulated ? ToastKind.warning : ToastKind.success,
      );
      await svc.refresh();
    } catch (e) {
      schedules.assignAll(previous);
      showToast('Schedule not saved: $e', kind: ToastKind.error);
    } finally {
      saving.value = false;
    }
  }
}
