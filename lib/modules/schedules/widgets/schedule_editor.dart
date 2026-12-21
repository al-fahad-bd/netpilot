import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../core/models/schedule_model.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/limit_selector.dart';
import '../controllers/schedules_controller.dart';

Future<void> showScheduleEditor(
  BuildContext context, {
  ScheduleModel? existing,
}) async {
  final ctrl = Get.find<SchedulesController>();
  final devices = ctrl.svc.devices.toList();
  if (devices.isEmpty) return;

  var deviceId = existing?.deviceId ?? devices.first.id;
  var days = existing?.days ?? ScheduleDays.everyDay;
  var start = existing?.start ?? const TimeOfDay(hour: 9, minute: 0);
  var end = existing?.end ?? const TimeOfDay(hour: 18, minute: 0);
  var action = existing?.action ?? ScheduleAction.limit;
  var down = existing?.downloadLimitBps ?? 5000000;
  var up = existing?.uploadLimitBps ?? 2000000;

  final saved = await showDialog<ScheduleModel>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        Future<void> pick(bool isStart) async {
          final t = await showTimePicker(
            context: ctx,
            initialTime: isStart ? start : end,
          );
          if (t != null) setState(() => isStart ? start = t : end = t);
        }

        Widget label(String s) => Padding(
          padding: const EdgeInsets.only(bottom: 6, top: 14),
          child: Text(s, style: ctx.text.bodySmall),
        );

        return AlertDialog(
          title: Text(
            existing == null ? 'New schedule' : 'Edit schedule',
            style: ctx.text.titleLarge,
          ),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                label('Device'),
                DropdownButtonFormField<String>(
                  initialValue: deviceId,
                  isDense: true,
                  items: [
                    for (final d in devices)
                      DropdownMenuItem(value: d.id, child: Text(d.displayName)),
                  ],
                  onChanged: (v) => setState(() => deviceId = v ?? deviceId),
                ),
                label('Days'),
                SegmentedButton<ScheduleDays>(
                  showSelectedIcon: false,
                  emptySelectionAllowed: days == ScheduleDays.custom,
                  segments: [
                    for (final d in ScheduleDays.presets)
                      ButtonSegment(value: d, label: Text(d.label)),
                  ],
                  selected: days == ScheduleDays.custom ? {} : {days},
                  onSelectionChanged: (s) {
                    if (s.isNotEmpty) setState(() => days = s.first);
                  },
                ),
                if (days == ScheduleDays.custom && existing != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Custom days: ${existing.daysLabel}',
                      style: ctx.text.bodySmall,
                    ),
                  ),
                label('Time window'),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => pick(true),
                        child: Text('From  ${start.format(ctx)}'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => pick(false),
                        child: Text('To  ${end.format(ctx)}'),
                      ),
                    ),
                  ],
                ),
                label('Action'),
                SegmentedButton<ScheduleAction>(
                  showSelectedIcon: false,
                  segments: [
                    for (final a in ScheduleAction.values)
                      ButtonSegment(value: a, label: Text(a.label)),
                  ],
                  selected: {action},
                  onSelectionChanged: (s) => setState(() => action = s.first),
                ),
                if (action == ScheduleAction.limit) ...[
                  const SizedBox(height: 12),
                  LimitSelector(
                    label: 'Download',
                    download: true,
                    value: down,
                    onChanged: (v) => setState(() => down = v),
                  ),
                  LimitSelector(
                    label: 'Upload',
                    download: false,
                    value: up,
                    onChanged: (v) => setState(() => up = v),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(
                ScheduleModel(
                  id:
                      existing?.id ??
                      DateTime.now().microsecondsSinceEpoch.toString(),
                  deviceId: deviceId,
                  days: days,
                  customDaysMask: existing?.customDaysMask ?? 0,
                  start: start,
                  end: end,
                  action: action,
                  downloadLimitBps: action == ScheduleAction.limit ? down : 0,
                  uploadLimitBps: action == ScheduleAction.limit ? up : 0,
                  enabled: existing?.enabled ?? true,
                ),
              ),
              child: const Text('Save'),
            ),
          ],
        );
      },
    ),
  );
  if (saved != null) await ctrl.save(saved);
}
