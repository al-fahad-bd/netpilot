import 'package:get/get.dart';

import '../../../core/models/network_models.dart';
import '../../../core/models/traffic_models.dart';
import '../../../data/repositories/analytics_repository.dart';

import '../../../core/services/hotspot_service.dart';
import '../../../core/services/settings_service.dart';
import '../../../core/utils/feedback.dart';

class SettingsController extends GetxController {
  final HotspotService svc = Get.find();
  final SettingsService settings = Get.find();

  final AnalyticsRepository _analytics = Get.find();

  final restoring = false.obs;
  final serviceBusy = false.obs;
  final history = HistoryStatus.none.obs;
  final historyBusy = false.obs;

  @override
  void onInit() {
    super.onInit();
    loadHistory();
  }

  Future<void> loadHistory() async {
    try {
      history.value = await _analytics.status();
      settings.retentionDays.value = history.value.retentionDays;
    } catch (_) {
      // Bridge errors are reported on the dashboard.
    }
  }

  Future<void> setRetention(int days) => _historyOp(() async {
    final previous = settings.retentionDays.value;
    settings.retentionDays.value = days;
    try {
      history.value = await _analytics.setRetention(days);
      showToast('Keeping traffic history for $days days');
    } catch (_) {
      settings.retentionDays.value = previous;
      rethrow;
    }
  });

  Future<void> clearHistory() async {
    final ok = await confirm(
      title: 'Delete all traffic history?',
      message:
          'Removes every recorded byte count for the hotspot and all devices. Limits and blocks are not affected. '
          'This cannot be undone.',
      confirmLabel: 'Delete history',
      destructive: true,
    );
    if (!ok) return;
    await _historyOp(() async {
      history.value = await _analytics.clear();
      showToast('Traffic history deleted');
    });
  }

  Future<void> _historyOp(Future<void> Function() op) async {
    historyBusy.value = true;
    try {
      await op();
    } catch (e) {
      showToast('$e', kind: ToastKind.error);
    } finally {
      historyBusy.value = false;
    }
  }

  Future<void> installService() => _serviceOp(() async {
    final s = await svc.installService();
    showToast(switch (s.state) {
      ServiceState.enabled => 'Background service installed',
      ServiceState.requiresApproval => 'Approve "NetPilot" in System Settings → Login Items & Extensions',
      _ => 'Background service: ${s.label}',
    });
  });

  Future<void> openServiceSettings() => svc.openServiceSettings();

  Future<void> uninstallService() async {
    final ok = await confirm(
      title: 'Uninstall the background service?',
      message:
          'The service first removes every rule this app created, so all devices become unlimited and unblocked. '
          'Then macOS stops and unregisters it. Limits stop being enforced until you install it again.',
      confirmLabel: 'Uninstall',
      destructive: true,
    );
    if (!ok) return;
    await _serviceOp(() async {
      try {
        await svc.uninstallService();
      } on StateError catch (e) {
        final force = await confirm(
          title: 'Rules could not be removed',
          message:
              '${e.message}\n\nUninstall anyway? Any rules left behind can be removed later with: '
              'sudo hotspotctl restore --forget',
          confirmLabel: 'Uninstall anyway',
          destructive: true,
        );
        if (!force) return;
        await svc.uninstallService(force: true);
      }
      showToast('Background service uninstalled');
    });
  }

  /// Unregister + register: picks up a rebuilt helper binary.
  Future<void> reinstallService() => _serviceOp(() async {
    await svc.uninstallService(force: true);
    final s = await svc.installService();
    showToast('Background service reinstalled: ${s.label}');
  });

  Future<void> _serviceOp(Future<void> Function() op) async {
    serviceBusy.value = true;
    try {
      await op();
    } catch (e) {
      showToast('$e', kind: ToastKind.error);
    } finally {
      serviceBusy.value = false;
    }
  }

  Future<void> restoreDefaults() async {
    final ok = await confirm(
      title: 'Restore network defaults?',
      message:
          'Removes every rule this app created (its PF anchor, tables and dummynet pipes) and releases its PF '
          'reference. Rules owned by macOS or other apps are not touched. All devices become unlimited and unblocked.',
      confirmLabel: 'Restore defaults',
      destructive: true,
    );
    if (!ok) return;
    restoring.value = true;
    try {
      await svc.restoreDefaults();
      showToast(
        svc.isMock
            ? 'Defaults restored (simulated: mock backend)'
            : 'Application rules removed',
      );
    } catch (e) {
      showToast('Restore failed: $e', kind: ToastKind.error);
    } finally {
      restoring.value = false;
    }
  }
}
