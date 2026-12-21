import 'package:flutter/material.dart';
import 'package:get/get.dart';

enum AppSection {
  dashboard(
    'Dashboard',
    Icons.space_dashboard_outlined,
    Icons.space_dashboard_rounded,
  ),
  devices('Devices', Icons.devices_outlined, Icons.devices_rounded),
  bandwidth('Bandwidth Control', Icons.speed_outlined, Icons.speed_rounded),
  analytics(
    'Traffic Analytics',
    Icons.insights_outlined,
    Icons.insights_rounded,
  ),
  schedules('Schedules', Icons.schedule_outlined, Icons.schedule_rounded),
  settings('Settings', Icons.settings_outlined, Icons.settings_rounded);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  const AppSection(this.label, this.icon, this.selectedIcon);
}

class ShellController extends GetxController {
  final section = AppSection.dashboard.obs;

  void go(AppSection s) => section.value = s;
}
