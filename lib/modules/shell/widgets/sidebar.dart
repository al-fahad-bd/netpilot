import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../core/services/hotspot_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/indicators.dart';
import '../controllers/shell_controller.dart';

class Sidebar extends GetView<ShellController> {
  const Sidebar({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      width: 236,
      decoration: BoxDecoration(
        color: c.sidebar,
        border: Border(right: BorderSide(color: c.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Room for the macOS traffic lights (transparent title bar).
          const SizedBox(height: 46),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
            child: Row(
              children: [
                Image.asset('assets/app_icon.png', width: 26, height: 26),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'NetPilot',
                        style: context.text.titleMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        'Hotspot Manager',
                        style: context.text.labelSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          for (final s in AppSection.values) _NavItem(section: s),
          const Spacer(),
          const _StatusFooter(),
        ],
      ),
    );
  }
}

class _NavItem extends GetView<ShellController> {
  const _NavItem({required this.section});
  final AppSection section;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Obx(() {
      final selected = controller.section.value == section;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
        child: Material(
          color: selected ? c.text.withValues(alpha: 0.08) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => controller.go(section),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              child: Row(
                children: [
                  Icon(
                    selected ? section.selectedIcon : section.icon,
                    size: 16,
                    color: selected ? c.accent : c.textMuted,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      section.label,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: c.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _StatusFooter extends StatelessWidget {
  const _StatusFooter();

  @override
  Widget build(BuildContext context) {
    final svc = Get.find<HotspotService>();
    final c = context.colors;
    Widget row(String label, String value, Tone tone) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: toneColor(context, tone),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: context.text.bodySmall,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              value,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: c.text.withValues(alpha: 0.8),
              ),
            ),
          ),
        ],
      ),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 18, 16),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: Obx(() {
        final s = svc.status.value;
        final caps = svc.capabilities.value;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (svc.isMock) ...[
              const StatusPill(
                'MOCK DATA',
                tone: Tone.mock,
                icon: Icons.science_outlined,
              ),
              const SizedBox(height: 8),
            ],
            row(
              'Internet',
              s.internetAvailable ? 'Connected' : 'Offline',
              s.internetAvailable ? Tone.success : Tone.danger,
            ),
            row(
              'Hotspot',
              s.internetSharingEnabled ? (s.lanInterface ?? 'Active') : 'Off',
              s.internetSharingEnabled ? Tone.success : Tone.danger,
            ),
            row(
              'Shaping',
              caps == null
                  ? '…'
                  : caps.isSimulated
                  ? 'Simulated'
                  : s.trafficShapingAvailable
                  ? 'Active'
                  : 'Unavailable',
              caps?.isSimulated ?? false
                  ? Tone.mock
                  : s.trafficShapingAvailable
                  ? Tone.success
                  : Tone.warning,
            ),
            row(
              'Service',
              s.helperServiceRunning ? 'Running' : 'Not running',
              s.helperServiceRunning ? Tone.success : Tone.warning,
            ),
          ],
        );
      }),
    );
  }
}
