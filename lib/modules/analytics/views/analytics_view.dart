import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../core/models/traffic_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/indicators.dart';
import '../../../core/widgets/panel.dart';
import '../../../core/widgets/traffic_chart.dart';
import '../controllers/analytics_controller.dart';
import '../widgets/usage_charts.dart';

class AnalyticsView extends GetView<AnalyticsController> {
  const AnalyticsView({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final svc = controller.svc;
    return PageScaffold(
      title: 'Traffic Analytics',
      actions: [
        Obx(
          () => _DevicePicker(
            value: controller.deviceId.value,
            devices: [
              for (final d in svc.devices) (d.id, d.displayName),
              if (controller.byDevice.any((u) => u.deviceId == otherDevicesId))
                (otherDevicesId, 'Other devices'),
            ],
            onChanged: controller.selectDevice,
          ),
        ),
      ],
      children: [
        Obx(
          () => Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<UsageRange>(
                showSelectedIcon: false,
                segments: [
                  for (final r in UsageRange.values)
                    ButtonSegment(value: r, label: Text(r.label)),
                ],
                selected: {controller.range.value},
                onSelectionChanged: (s) => controller.range.value = s.first,
              ),
              if (controller.loading.value)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              if (svc.isMock)
                const StatusPill(
                  'Mock history',
                  tone: Tone.mock,
                  icon: Icons.science_outlined,
                ),
            ],
          ),
        ),
        Obx(() {
          final days = controller.series.length;
          final total = controller.totalDown + controller.totalUp;
          return ResponsiveRow(
            minItemWidth: 150,
            children: [
              StatTile(
                label: 'Downloaded',
                value: Fmt.bytes(controller.totalDown),
                icon: Icons.arrow_downward_rounded,
                color: c.download,
              ),
              StatTile(
                label: 'Uploaded',
                value: Fmt.bytes(controller.totalUp),
                icon: Icons.arrow_upward_rounded,
                color: c.upload,
              ),
              StatTile(
                label: 'Total',
                value: Fmt.bytes(total),
                icon: Icons.data_usage_rounded,
              ),
              StatTile(
                label: controller.range.value == UsageRange.monthly
                    ? 'Average per month'
                    : 'Average per day',
                value: Fmt.bytes(days == 0 ? 0 : total ~/ days),
                icon: Icons.calendar_today_rounded,
              ),
            ],
          );
        }),
        Obx(() {
          final monthly = controller.range.value == UsageRange.monthly;
          final id = controller.deviceId.value;
          final name = id == null
              ? 'All devices'
              : id == otherDevicesId
              ? 'Other devices (not measured individually)'
              : svc.byId(id)?.displayName ??
                    controller.byDevice
                        .firstWhereOrNull((u) => u.deviceId == id)
                        ?.name ??
                    'Device';
          final st = controller.status.value;
          final allZero = controller.series.every((d) => d.totalBytes == 0);
          return Panel(
            title: monthly
                ? 'Monthly data consumption'
                : 'Daily data consumption',
            subtitle: name,
            trailing: ChartLegend(
              items: [('Download', c.download), ('Upload', c.upload)],
            ),
            child: controller.error.value != null
                ? EmptyState(
                    icon: Icons.error_outline_rounded,
                    title: 'Could not read history',
                    message: controller.error.value!,
                  )
                : !st.available && !controller.loading.value
                ? EmptyState(
                    icon: Icons.query_stats_rounded,
                    title: 'No history yet',
                    message: st.recording
                        ? 'The background service is recording. The first data appears within a minute.'
                        : 'History is recorded by the background service, also while this app is closed. '
                              'Install it in Settings → Background service. Live speed charts below are real.',
                  )
                : allZero && !controller.loading.value
                ? EmptyState(
                    icon: Icons.query_stats_rounded,
                    title: 'No traffic recorded in this period',
                    message: st.recording
                        ? 'History is kept only while the background service runs and Internet Sharing is on.'
                        : 'The background service is not running, so nothing new is being recorded.',
                  )
                : UsageBarChart(
                    rows: controller.series.toList(),
                    monthly: monthly,
                  ),
          );
        }),
        Panel(
          title: 'Data usage by device',
          subtitle: 'Click a row to filter',
          child: Obx(
            () => DeviceUsageBars(
              rows: controller.byDevice.toList(),
              selectedId: controller.deviceId.value,
              onTap: (id) => controller.selectDevice(
                controller.deviceId.value == id ? null : id,
              ),
            ),
          ),
        ),
        ResponsiveRow(
          minItemWidth: 380,
          children: [
            Panel(
              title: 'Download speed',
              subtitle: 'Last 60 seconds',
              child: Obx(
                () => TrafficChart(
                  samples: svc.history.toList(),
                  showUpload: false,
                  height: 180,
                ),
              ),
            ),
            Panel(
              title: 'Upload speed',
              subtitle: 'Last 60 seconds',
              child: Obx(
                () => TrafficChart(
                  samples: svc.history.toList(),
                  showDownload: false,
                  height: 180,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DevicePicker extends StatelessWidget {
  const _DevicePicker({
    required this.value,
    required this.devices,
    required this.onChanged,
  });
  final String? value;
  final List<(String, String)> devices;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final label = value == null
        ? 'All devices'
        : devices.firstWhereOrNull((d) => d.$1 == value)?.$2 ?? 'Device';
    return PopupMenuButton<String>(
      position: PopupMenuPosition.under,
      tooltip: 'Filter by device',
      onSelected: (v) => onChanged(v == '*' ? null : v),
      itemBuilder: (_) => [
        const PopupMenuItem(value: '*', height: 32, child: Text('All devices')),
        const PopupMenuDivider(),
        for (final (id, name) in devices)
          PopupMenuItem(value: id, height: 32, child: Text(name)),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          border: Border.all(color: context.colors.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.filter_list_rounded, size: 16),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.unfold_more_rounded,
              size: 14,
              color: context.colors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}
