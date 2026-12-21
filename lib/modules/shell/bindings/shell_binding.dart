import 'package:get/get.dart';

import '../../analytics/bindings/analytics_binding.dart';
import '../../bandwidth/bindings/bandwidth_binding.dart';
import '../../dashboard/bindings/dashboard_binding.dart';
import '../../devices/bindings/devices_binding.dart';
import '../../schedules/bindings/schedules_binding.dart';
import '../../settings/bindings/settings_binding.dart';
import '../controllers/shell_controller.dart';

/// The shell hosts every section, so it pulls in each module's binding.
/// Module controllers are lazy and survive section switches (fenix).
class ShellBinding extends Bindings {
  @override
  void dependencies() {
    Get.put(ShellController());
    DashboardBinding().dependencies();
    DevicesBinding().dependencies();
    BandwidthBinding().dependencies();
    AnalyticsBinding().dependencies();
    SchedulesBinding().dependencies();
    SettingsBinding().dependencies();
  }
}
