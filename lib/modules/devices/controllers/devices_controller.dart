import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../core/models/device_model.dart';
import '../../../core/services/hotspot_service.dart';
import '../../../core/utils/feedback.dart';
import '../../analytics/controllers/analytics_controller.dart';
import '../../shell/controllers/shell_controller.dart';

enum DeviceFilter {
  all('All'),
  online('Online'),
  offline('Offline'),
  limited('Limited'),
  blocked('Blocked');

  final String label;
  const DeviceFilter(this.label);
}

class DevicesController extends GetxController {
  final HotspotService svc = Get.find();

  final query = ''.obs;
  final filter = DeviceFilter.all.obs;

  static bool _matches(DeviceModel d, DeviceFilter f, String q) {
    final ok = switch (f) {
      DeviceFilter.all => true,
      DeviceFilter.online => d.isConnected,
      DeviceFilter.offline => !d.isConnected,
      DeviceFilter.limited => d.isLimited,
      DeviceFilter.blocked => d.isBlocked,
    };
    if (!ok) return false;
    if (q.isEmpty) return true;
    return [
      d.name,
      d.hostname,
      d.ipAddress,
      d.macAddress,
      ...d.ipv6Addresses,
    ].whereType<String>().any((s) => s.toLowerCase().contains(q));
  }

  List<DeviceModel> get visible {
    final q = query.value.trim().toLowerCase();
    final list = svc.devices
        .where((d) => _matches(d, filter.value, q))
        .toList();
    list.sort((a, b) {
      if (a.isConnected != b.isConnected) return a.isConnected ? -1 : 1;
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });
    return list;
  }

  /// Count per filter tab, respecting the current search text.
  int count(DeviceFilter f) {
    final q = query.value.trim().toLowerCase();
    return svc.devices.where((d) => _matches(d, f, q)).length;
  }

  Future<void> applyLimits(DeviceModel d, int down, int up) async {
    final r = await svc.applyLimits(d.id, downloadBps: down, uploadBps: up);
    showPolicyResult(r, 'Limits applied to ${d.displayName}');
  }

  Future<void> removeLimits(DeviceModel d) async {
    final r = await svc.removeLimits(d.id);
    showPolicyResult(r, 'Limits removed for ${d.displayName}');
  }

  Future<void> toggleBlock(DeviceModel d) async {
    if (!d.isBlocked) {
      final ok = await confirm(
        title: 'Block ${d.displayName}?',
        message:
            'The device will lose internet access through this Mac. It stays connected to the hotspot '
            'and remains in this list. Open connections are dropped.',
        confirmLabel: 'Block',
        destructive: true,
      );
      if (!ok) return;
    }
    final r = await svc.setBlocked(d.id, !d.isBlocked);
    showPolicyResult(
      r,
      d.isBlocked ? 'Unblocked ${d.displayName}' : 'Blocked ${d.displayName}',
    );
  }

  void toggleTrusted(DeviceModel d) => svc.setTrusted(d.id, !d.isTrusted);

  Future<void> rename(DeviceModel d) async {
    final ctrl = TextEditingController(text: d.name ?? '');
    final result = await Get.dialog<String>(
      AlertDialog(
        title: const Text(
          'Rename device',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        content: SizedBox(
          width: 340,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            maxLength: 40,
            decoration: InputDecoration(
              hintText: d.hostname ?? 'Device name',
              helperText: 'Leave empty to use the hostname',
            ),
            onSubmitted: (v) => Get.back(result: v),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Get.back(result: ctrl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (result != null) svc.rename(d.id, result);
  }

  void viewUsage(DeviceModel d) {
    Get.find<AnalyticsController>().selectDevice(d.id);
    Get.find<ShellController>().go(AppSection.analytics);
  }
}
