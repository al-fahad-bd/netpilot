import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// UI preferences. In memory for Phase 2; persisted with shared_preferences
/// or SQLite application_settings in a later phase.
class SettingsService extends GetxService {
  final themeMode = ThemeMode.system.obs;
  final retentionDays = 90.obs;
  final logLevel = 'Info'.obs;
  final launchAtLogin = false.obs;

  void setThemeMode(ThemeMode mode) {
    themeMode.value = mode;
    Get.changeThemeMode(mode);
  }
}
