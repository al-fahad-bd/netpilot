// Retina screenshots for the README, from demo data.
//
//   flutter test tool/screenshots/readme_shots_test.dart --update-goldens
//   python3 tool/screenshots/compose_readme_images.py
//
// Raw shots land in tool/screenshots/out/readme/; the composer frames them
// into docs/images/.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:netpilot/core/models/traffic_models.dart';
import 'package:netpilot/core/services/hotspot_service.dart';
import 'package:netpilot/core/services/settings_service.dart';
import 'package:netpilot/main.dart';

import 'demo_backend.dart';

Future<void> _font(String family, String path) async {
  final bytes = File(path).readAsBytesSync();
  await (FontLoader(family)..addFont(Future.value(ByteData.view(bytes.buffer)))).load();
}

Future<void> _loadFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT']!;
  for (final f in ['.AppleSystemUIFont', '.SF UI Text', '.SF UI Display', 'CupertinoSystemText', 'CupertinoSystemDisplay', 'Roboto', 'FlutterTest']) {
    await _font(f, '/System/Library/Fonts/SFNS.ttf');
  }
  await _font('MaterialIcons', '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
}

List<TrafficSample> _history() {
  final now = DateTime.now();
  return [
    for (var i = 90; i >= 0; i--)
      () {
        final t = 90 - i;
        final burst = t > 38 && t < 66 ? 5200000 + 1300000 * math.sin(t / 2.3) : 0;
        return TrafficSample(
          now.subtract(Duration(seconds: i)),
          (2100000 + 700000 * math.sin(t / 5) + 300000 * math.sin(t / 1.7) + burst).round(),
          (420000 + 160000 * math.cos(t / 4) + burst * 0.11).round(),
        );
      }(),
  ];
}

void main() {
  for (final mode in [ThemeMode.dark, ThemeMode.light]) {
    testWidgets('readme ${mode.name}', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await tester.runAsync(_loadFonts);
      tester.view.physicalSize = const Size(2560, 1640);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);

      await tester.runAsync(() => initServices(DemoBackend()));
      Get.find<SettingsService>().themeMode.value = mode;
      await tester.pumpWidget(const HotspotApp());
      // Let the sidebar icon asset decode.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump(const Duration(seconds: 2));

      final svc = Get.find<HotspotService>();
      svc.history.assignAll(_history());
      svc.totalDownloadBps.value = svc.history.last.downloadBps;
      svc.totalUploadBps.value = svc.history.last.uploadBps;

      for (final nav in ['Dashboard', 'Devices', 'Bandwidth Control', 'Traffic Analytics', 'Schedules']) {
        await tester.tap(find.text(nav).first);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
        await expectLater(
          find.byType(HotspotApp),
          matchesGoldenFile('out/readme/${mode.name}_${nav.toLowerCase().replaceAll(' ', '_')}.png'),
        );
      }

      svc.onClose();
      Get.reset();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
