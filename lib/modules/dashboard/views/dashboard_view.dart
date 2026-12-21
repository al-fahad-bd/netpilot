import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../core/models/network_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/indicators.dart';
import '../../../core/widgets/panel.dart';
import '../../../core/widgets/traffic_chart.dart';
import '../controllers/dashboard_controller.dart';
import '../widgets/device_activity_row.dart';

class DashboardView extends GetView<DashboardController> {
  const DashboardView({super.key});

  @override
  Widget build(BuildContext context) {
    final svc = controller.svc;
    final c = context.colors;
    return PageScaffold(
      title: 'Dashboard',
      actions: [
        OutlinedButton.icon(
          onPressed: svc.refresh,
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: const Text('Refresh'),
        ),
      ],
      children: [
        Obx(() {
          final err = svc.lastError.value;
          final st = svc.status.value;
          if (err != null) {
            return Notice(
              'Could not read network state: $err',
              tone: Tone.danger,
            );
          }
          if (!svc.loading.value && !st.internetSharingEnabled) {
            return const Notice(
              'macOS Internet Sharing is not active. Turn it on in System Settings → General → Sharing '
              '→ Internet Sharing. This page updates automatically.',
              tone: Tone.danger,
            );
          }
          return const SizedBox.shrink();
        }),
        Obx(
          () => _HealthRow(
            status: svc.status.value,
            caps: svc.capabilities.value,
          ),
        ),
        Obx(
          () => ResponsiveRow(
            minItemWidth: 150,
            children: [
              StatTile(
                label: 'Connected devices',
                value: '${controller.online.length}',
                icon: Icons.devices_rounded,
                caption:
                    '${controller.limitedCount} limited · ${controller.blockedCount} blocked',
              ),
              StatTile(
                label: 'Download',
                value: Fmt.rate(svc.totalDownloadBps.value),
                icon: Icons.arrow_downward_rounded,
                color: c.download,
                caption: 'To clients',
              ),
              StatTile(
                label: 'Upload',
                value: Fmt.rate(svc.totalUploadBps.value),
                icon: Icons.arrow_upward_rounded,
                color: c.upload,
                caption: 'From clients',
              ),
              StatTile(
                label: 'Data today',
                value: controller.hasHistory.value
                    ? Fmt.bytes(controller.todayBytes.value)
                    : '—',
                icon: Icons.data_usage_rounded,
                caption: controller.hasHistory.value
                    ? '${Fmt.bytes(controller.monthBytes.value)} this month'
                    : 'Needs the background service',
              ),
            ],
          ),
        ),
        Panel(
          title: 'Network traffic',
          subtitle: 'Last 60 seconds',
          trailing: Obx(
            () => ChartLegend(
              items: [('Download', c.download), ('Upload', c.upload)],
              values: [
                Fmt.rate(svc.totalDownloadBps.value),
                Fmt.rate(svc.totalUploadBps.value),
              ],
            ),
          ),
          child: Obx(
            () => TrafficChart(samples: svc.history.toList(), height: 260),
          ),
        ),
        Panel(
          title: 'Connected devices',
          trailing: TextButton(
            onPressed: controller.openDevices,
            child: const Text('Manage devices'),
          ),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Obx(() {
            final list = controller.online;
            if (list.isEmpty) {
              return const EmptyState(
                icon: Icons.wifi_off_rounded,
                title: 'No devices connected',
                message: 'Devices appear here when they join the hotspot.',
              );
            }
            return Column(
              children: [
                const DeviceActivityHeader(),
                for (final d in list) DeviceActivityRow(device: d),
              ],
            );
          }),
        ),
      ],
    );
  }
}

class _HealthRow extends StatelessWidget {
  const _HealthRow({required this.status, required this.caps});
  final NetworkStatusModel status;
  final ShaperCapabilities? caps;

  @override
  Widget build(BuildContext context) {
    final simulated = caps?.isSimulated ?? false;
    Widget item(
      IconData icon,
      String label,
      String value,
      Tone tone,
      String detail,
    ) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 13, color: context.colors.textMuted),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    style: context.text.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            StatusPill(value, tone: tone),
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.only(left: 13),
              child: Text(
                detail,
                style: context.text.labelSmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );
    }

    return Panel(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: ResponsiveRow(
        minItemWidth: 150,
        children: [
          item(
            Icons.public_rounded,
            'Internet',
            status.internetAvailable ? 'Connected' : 'Disconnected',
            status.internetAvailable ? Tone.success : Tone.danger,
            'via ${status.upstreamInterface ?? '—'}',
          ),
          item(
            Icons.wifi_tethering_rounded,
            'Hotspot',
            status.internetSharingEnabled ? 'Active' : 'Off',
            status.internetSharingEnabled ? Tone.success : Tone.danger,
            '${status.lanInterface ?? '—'} · ${status.subnet ?? ''}',
          ),
          item(
            Icons.speed_rounded,
            'Traffic shaping',
            simulated
                ? 'Simulated'
                : status.trafficShapingAvailable
                ? 'Enforcing'
                : 'Unavailable',
            simulated
                ? Tone.mock
                : status.trafficShapingAvailable
                ? Tone.success
                : Tone.warning,
            'PF + dummynet',
          ),
          item(
            Icons.shield_outlined,
            'Background service',
            status.helperServiceRunning ? 'Running' : 'Not running',
            status.helperServiceRunning ? Tone.success : Tone.warning,
            'Privileged helper',
          ),
        ],
      ),
    );
  }
}
