import 'package:get/get.dart';

import '../controllers/bandwidth_controller.dart';

class BandwidthBinding extends Bindings {
  @override
  void dependencies() => Get.lazyPut(() => BandwidthController(), fenix: true);
}
