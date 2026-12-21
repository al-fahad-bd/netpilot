import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'core/routes/app_pages.dart';
import 'core/services/hotspot_service.dart';
import 'core/services/network_backend.dart';
import 'core/services/settings_service.dart';
import 'core/theme/app_theme.dart';
import 'data/mock/mock_network_backend.dart';
import 'data/native/native_network_backend.dart';
import 'data/repositories/analytics_repository.dart';

/// Backend selection. Default is the real macOS backend.
///   flutter run -d macos                            # native (real data)
///   flutter run -d macos --dart-define=BACKEND=mock # simulated, UI work only
const _backendName = String.fromEnvironment('BACKEND', defaultValue: 'native');

NetworkBackend _createBackend() => switch (_backendName) {
  'native' => NativeNetworkBackend(),
  'mock' => MockNetworkBackend(),
  _ => throw UnsupportedError(
    'Backend "$_backendName" is not implemented yet (Phase 3).',
  ),
};

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initServices(_createBackend());
  runApp(const HotspotApp());
}

Future<void> initServices(NetworkBackend backend) async {
  Get.put(SettingsService(), permanent: true);
  Get.put(AnalyticsRepository(backend), permanent: true);
  await Get.putAsync(() => HotspotService(backend).init(), permanent: true);
}

class HotspotApp extends StatelessWidget {
  const HotspotApp({super.key});

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      title: 'NetPilot',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: Get.find<SettingsService>().themeMode.value,
      initialRoute: Routes.shell,
      getPages: AppPages.pages,
      defaultTransition: Transition.noTransition,
    );
  }
}
