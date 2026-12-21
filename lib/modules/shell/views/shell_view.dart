import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../analytics/views/analytics_view.dart';
import '../../bandwidth/views/bandwidth_view.dart';
import '../../dashboard/views/dashboard_view.dart';
import '../../devices/views/devices_view.dart';
import '../../schedules/views/schedules_view.dart';
import '../../settings/views/settings_view.dart';
import '../controllers/shell_controller.dart';
import '../widgets/sidebar.dart';

class ShellView extends GetView<ShellController> {
  const ShellView({super.key});

  Widget _page(AppSection s) => switch (s) {
    AppSection.dashboard => const DashboardView(),
    AppSection.devices => const DevicesView(),
    AppSection.bandwidth => const BandwidthView(),
    AppSection.analytics => const AnalyticsView(),
    AppSection.schedules => const SchedulesView(),
    AppSection.settings => const SettingsView(),
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Sidebar(),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 18), // title bar area
              child: Obx(() {
                final s = controller.section.value;
                return AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  switchInCurve: Curves.easeOut,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween(
                        begin: const Offset(0, 0.01),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  ),
                  child: KeyedSubtree(key: ValueKey(s), child: _page(s)),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}
