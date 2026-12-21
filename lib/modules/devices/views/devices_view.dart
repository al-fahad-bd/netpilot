import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../core/widgets/indicators.dart';
import '../../../core/widgets/panel.dart';
import '../controllers/devices_controller.dart';
import '../widgets/device_card.dart';

class DevicesView extends GetView<DevicesController> {
  const DevicesView({super.key});

  @override
  Widget build(BuildContext context) {
    return PageScaffold(
      title: 'Devices',
      subtitle: 'Everything that has joined the hotspot',
      actions: [
        SizedBox(
          width: 240,
          child: TextField(
            onChanged: (v) => controller.query.value = v,
            decoration: const InputDecoration(
              hintText: 'Search name, IP or MAC',
              prefixIcon: Icon(Icons.search_rounded, size: 16),
              prefixIconConstraints: BoxConstraints(minWidth: 36),
            ),
          ),
        ),
      ],
      children: [
        Obx(() {
          final caps = controller.svc.capabilities.value;
          if (caps == null || caps.available) return const SizedBox.shrink();
          return Notice(
            '${caps.notes.isNotEmpty ? caps.notes.first : 'The traffic-shaping backend is unavailable.'} '
            'Limits and blocks are read-only until the background service runs (Settings → Background service).',
          );
        }),
        Obx(
          () => Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<DeviceFilter>(
                showSelectedIcon: false,
                segments: [
                  for (final f in DeviceFilter.values)
                    ButtonSegment(
                      value: f,
                      label: Text('${f.label}  ${controller.count(f)}'),
                    ),
                ],
                selected: {controller.filter.value},
                onSelectionChanged: (s) => controller.filter.value = s.first,
              ),
              if (controller.svc.isMock)
                const StatusPill(
                  'Mock data',
                  tone: Tone.mock,
                  icon: Icons.science_outlined,
                ),
            ],
          ),
        ),
        Obx(() {
          final list = controller.visible;
          if (list.isEmpty) {
            return const Panel(
              child: EmptyState(
                icon: Icons.search_off_rounded,
                title: 'No matching devices',
                message: 'Try another filter or search term.',
              ),
            );
          }
          return LayoutBuilder(
            builder: (context, box) {
              const gap = 16.0;
              final cols = (box.maxWidth / 380).floor().clamp(1, 4);
              final w = (box.maxWidth - gap * (cols - 1)) / cols;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final d in list)
                    SizedBox(
                      width: w,
                      child: DeviceCard(key: ValueKey(d.id), device: d),
                    ),
                ],
              );
            },
          );
        }),
      ],
    );
  }
}
