import 'package:get/get.dart';

import '../../modules/shell/bindings/shell_binding.dart';
import '../../modules/shell/views/shell_view.dart';

abstract final class Routes {
  static const shell = '/';
}

abstract final class AppPages {
  static final pages = [
    GetPage(
      name: Routes.shell,
      page: () => const ShellView(),
      binding: ShellBinding(),
    ),
  ];
}
