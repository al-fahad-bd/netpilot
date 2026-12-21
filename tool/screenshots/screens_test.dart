// Renders every section with the mock backend and real macOS fonts, for design review.
//
//   flutter test tool/screenshots/screens_test.dart --update-goldens
//
// PNGs land in tool/screenshots/out/. Not part of the normal test run.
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
import 'package:netpilot/data/mock/mock_network_backend.dart';
import 'package:netpilot/main.dart';

Future<void> _font(String family, String path) async {
  final bytes = File(path).readAsBytesSync();
  final loader = FontLoader(family)
    ..addFont(Future.value(ByteData.view(bytes.buffer)));
  await loader.load();
}

Future<void> _loadFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT']!;
  for (final family in ['.AppleSystemUIFont', '.SF UI Text', '.SF UI Display', 'CupertinoSystemText', 'CupertinoSystemDisplay', 'Roboto', 'FlutterTest']) {
    await _font(family, '/System/Library/Fonts/SFNS.ttf');
  }
  await _font('SF Mono', '/System/Library/Fonts/SFNSMono.ttf');
  await _font('MaterialIcons', '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
}

void main() {
  for (final mode in [ThemeMode.dark, ThemeMode.light]) {
    testWidgets('screens ${mode.name}', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await tester.runAsync(_loadFonts);
      final narrow = Platform.environment['NARROW'] == '1';
      tester.view.physicalSize = narrow ? const Size(1040, 680) : const Size(1280, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.runAsync(() => initServices(MockNetworkBackend()));
      Get.find<SettingsService>().themeMode.value = mode;
      await tester.pumpWidget(const HotspotApp());
      await tester.pump(const Duration(seconds: 2));
      // The mock's timers don't run under the fake clock: seed 90 s of live samples.
      final now = DateTime.now();
      Get.find<HotspotService>().history.assignAll([
        for (var i = 90; i >= 0; i--)
          () {
            final t = 90 - i;
            final burst = t > 40 && t < 62 ? 900000 + 250000 * math.sin(t / 2) : 0;
            return TrafficSample(
              now.subtract(Duration(seconds: i)),
              (110000 + 60000 * math.sin(t / 5) + burst).round(),
              (35000 + 15000 * math.cos(t / 4) + burst * 0.12).round(),
            );
          }(),
      ]);
      await tester.pump(const Duration(milliseconds: 100));

      for (final nav in ['Dashboard', 'Devices', 'Bandwidth Control', 'Traffic Analytics', 'Schedules', 'Settings']) {
        await tester.tap(find.text(nav).first);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        await expectLater(
          find.byType(HotspotApp),
          matchesGoldenFile('out/${narrow ? 'narrow_' : ''}${mode.name}_${nav.toLowerCase().replaceAll(' ', '_')}.png'),
        );
      }

      Get.find<HotspotService>().onClose();
      Get.reset();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
