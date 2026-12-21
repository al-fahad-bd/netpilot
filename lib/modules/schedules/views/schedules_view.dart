import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../core/models/schedule_model.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/indicators.dart';
import '../../../core/widgets/panel.dart';
import '../controllers/schedules_controller.dart';
import '../widgets/schedule_editor.dart';

class SchedulesView extends GetView<SchedulesController> {
  const SchedulesView({super.key});

  @override
  Widget build(BuildContext context) {
    return PageScaffold(
      title: 'Schedules',
      subtitle: 'Time-based limits and blocks',
      actions: [
        Obx(
          () => FilledButton.icon(
            onPressed:
                controller.enforcementAvailable && !controller.saving.value
                ? () => showScheduleEditor(context)
                : null,
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const Text('New schedule'),
          ),
        ),
      ],
      children: [
        Obx(
          () => controller.enforcementAvailable
              ? const SizedBox.shrink()
              : const Notice(
                  'The background service is not running, so schedules cannot be changed or enforced. '
                  'Install and approve it in Settings. Schedules run inside the service, so they keep '
                  'working when this app is closed.',
                ),
        ),
        Panel(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Obx(() {
            final list = controller.schedules;
            if (list.isEmpty) {
              return const EmptyState(
                icon: Icons.event_available_rounded,
                title: 'No schedules',
                message: 'Create one to change a device’s limits automatically by time of day.',
              );
            }
            final byDevice = <String, List<ScheduleModel>>{};
            for (final s in list) {
              byDevice.putIfAbsent(s.deviceId, () => []).add(s);
            }
            return Column(
              children: [
                for (final entry in byDevice.entries) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 4),
                    child: Row(
                      children: [
                        Text(
                          controller.deviceName(entry.key),
                          style: context.text.titleSmall,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${entry.value.length} rule${entry.value.length == 1 ? '' : 's'}',
                          style: context.text.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  for (final s in entry.value) _ScheduleRow(s: s),
                ],
              ],
            );
          }),
        ),
      ],
    );
  }
}

class _ScheduleRow extends GetView<SchedulesController> {
  const _ScheduleRow({required this.s});
  final ScheduleModel s;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final muted = !s.enabled;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          Icon(Icons.schedule_rounded, size: 15, color: c.textMuted),
          const SizedBox(width: 12),
          SizedBox(
            width: 150,
            child: Text(
              '${s.start.format(context)} – ${s.end.format(context)}',
              style: context.text.titleSmall?.copyWith(
                color: muted ? c.textMuted : c.text,
              ),
            ),
          ),
          SizedBox(
            width: 110,
            child: Text(s.daysLabel, style: context.text.bodySmall),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: s.action == ScheduleAction.block
                  ? const StatusPill('Block internet', tone: Tone.danger)
                  : Text(
                      '↓ ${Fmt.limit(s.downloadLimitBps)}   ↑ ${Fmt.limit(s.uploadLimitBps)}',
                      style: context.text.bodyMedium?.copyWith(
                        color: muted ? c.textMuted : c.text,
                      ),
                    ),
            ),
          ),
          if (s.active && s.enabled)
            const Padding(
              padding: EdgeInsets.only(right: 6),
              child: StatusPill('Active now', tone: Tone.accent),
            ),
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Icons.edit_outlined, size: 16),
            onPressed: () => showScheduleEditor(context, existing: s),
          ),
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline_rounded, size: 16),
            onPressed: () => controller.remove(s),
          ),
          const SizedBox(width: 6),
          Transform.scale(
            scale: 0.78,
            child: Switch(
              value: s.enabled,
              onChanged: (_) => controller.toggle(s),
            ),
          ),
        ],
      ),
    );
  }
}
