import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:netpilot/core/services/hotspot_service.dart';
import 'package:netpilot/data/mock/mock_network_backend.dart';
import 'package:netpilot/main.dart';

void main() {
  for (final size in const [Size(1440, 1000), Size(1040, 680)]) {
    testWidgets(
      'every section renders with mock data at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.runAsync(() => initServices(MockNetworkBackend()));
        await tester.pumpWidget(const HotspotApp());
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('MOCK DATA'), findsOneWidget);
        expect(find.text('Connected devices'), findsWidgets);

        for (final (nav, heading) in [
          ('Devices', 'Search name, IP or MAC'),
          ('Bandwidth Control', 'Global budget'),
          ('Traffic Analytics', 'Data usage by device'),
          ('Schedules', 'New schedule'),
          ('Settings', 'Reset & recovery'),
          ('Dashboard', 'Network traffic'),
        ]) {
          await tester.tap(find.text(nav).first);
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.text(heading), findsWidgets, reason: 'section $nav');
          expect(tester.takeException(), isNull, reason: 'section $nav');
        }

        Get.find<HotspotService>().onClose();
        Get.reset();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(
          const Duration(seconds: 4),
        ); // let snackbars/animations settle
      },
    );
  }
}
