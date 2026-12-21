import 'package:get/get.dart';

import '../../../core/models/device_model.dart';
import '../../../core/models/network_models.dart';
import '../../../core/services/hotspot_service.dart';
import '../../../core/utils/feedback.dart';
import '../../shell/controllers/shell_controller.dart';

class BandwidthController extends GetxController {
  final HotspotService svc = Get.find();

  /// What the background service holds and how it is enforcing it.
  final budget = GlobalBudgetStatus.none.obs;

  /// Draft shown on the sliders until applied.
  final draftDownBps = 40000000.obs;
  final draftUpBps = 10000000.obs;
  final saving = false.obs;
  DateTime _lastLoad = DateTime.now();
  bool _draftTouched = false;

  bool get globalSupported =>
      svc.capabilities.value?.supportsGlobalBudget ?? false;

  bool get simulated => svc.capabilities.value?.isSimulated ?? false;

  /// The draft differs from what is stored (or no budget is set yet).
  bool get dirty {
    final b = budget.value;
    return !b.active ||
        draftDownBps.value != b.downloadBps ||
        draftUpBps.value != b.uploadBps;
  }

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
    try {
      final b = await svc.backend.shaper.getGlobalBudget();
      budget.value = b;
      if (!_draftTouched && b.active) {
        draftDownBps.value = b.downloadBps;
        draftUpBps.value = b.uploadBps;
      }
    } catch (_) {
      // Shown through capabilities / service status; keep the last value.
    }
  }

  void setDraftDown(int v) {
    _draftTouched = true;
    draftDownBps.value = v;
  }

  void setDraftUp(int v) {
    _draftTouched = true;
    draftUpBps.value = v;
  }

  Future<void> applyBudget() async {
    if (draftDownBps.value == 0 && draftUpBps.value == 0) {
      return turnOffBudget();
    }
    await _set(draftDownBps.value, draftUpBps.value, 'Global budget applied');
  }

  Future<void> turnOffBudget() => _set(0, 0, 'Global budget turned off');

  Future<void> _set(int down, int up, String done) async {
    saving.value = true;
    try {
      final b = await svc.backend.shaper.setGlobalBudget(
        downloadBps: down,
        uploadBps: up,
      );
      budget.value = b;
      _draftTouched = false;
      if (b.active) {
        draftDownBps.value = b.downloadBps;
        draftUpBps.value = b.uploadBps;
      }
      showToast(
        simulated ? '$done (simulated only, nothing enforced)' : done,
        kind: simulated ? ToastKind.warning : ToastKind.success,
      );
      await svc.refresh();
    } catch (e) {
      showToast('Global budget failed: $e', kind: ToastKind.error);
    } finally {
      saving.value = false;
    }
  }

  List<DeviceModel> get policies =>
      svc.devices
          .where((d) => d.isLimited || d.isBlocked || d.scheduleActive)
          .toList()
        ..sort((a, b) => a.displayName.compareTo(b.displayName));

  int get allocatedDown => policies
      .where((d) => !d.isBlocked)
      .fold(0, (s, d) => s + d.effectiveDownloadLimitBps);
  int get allocatedUp => policies
      .where((d) => !d.isBlocked)
      .fold(0, (s, d) => s + d.effectiveUploadLimitBps);

  Future<void> clearPolicy(DeviceModel d) async {
    if (d.isBlocked) {
      showPolicyResult(
        await svc.setBlocked(d.id, false),
        'Unblocked ${d.displayName}',
      );
    }
    if (d.isLimited) {
      showPolicyResult(
        await svc.removeLimits(d.id),
        'Limits removed for ${d.displayName}',
      );
    }
  }

  void editDevices() => Get.find<ShellController>().go(AppSection.devices);
}
