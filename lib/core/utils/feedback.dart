import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../models/network_models.dart';

enum ToastKind { info, success, warning, error }

/// Toast for a policy change. Plain when it worked; the detail stays honest
/// (simulated / not confirmed / failed) without shouting.
void showPolicyResult(PolicyResult r, String action) {
  if (!r.success) {
    showToast(
      '$action failed: ${r.errorMessage ?? r.errorCode ?? 'unknown error'}',
      kind: ToastKind.error,
    );
  } else if (r.verified) {
    showToast(action, kind: ToastKind.success);
  } else if (r.simulated) {
    showToast('$action (simulated, nothing enforced)', kind: ToastKind.warning);
  } else {
    showToast(
      '$action. Waiting for the system to confirm it.',
      kind: ToastKind.warning,
    );
  }
}

/// A small HUD-style message at the bottom of the content area.
void showToast(String message, {ToastKind kind = ToastKind.info}) {
  final dark = Get.isDarkMode;
  final (icon, iconColor) = switch (kind) {
    ToastKind.success => (
      Icons.check_circle_rounded,
      dark ? const Color(0xFF32D158) : const Color(0xFF28A745),
    ),
    ToastKind.warning => (
      Icons.error_rounded,
      dark ? const Color(0xFFFFAA33) : const Color(0xFFD48806),
    ),
    ToastKind.error => (
      Icons.cancel_rounded,
      dark ? const Color(0xFFFF5A50) : const Color(0xFFE0362C),
    ),
    ToastKind.info => (
      Icons.info_rounded,
      dark ? const Color(0xFF8D8D93) : const Color(0xFF86868B),
    ),
  };
  final bg = dark ? const Color(0xFF2B2B2F) : Colors.white;
  final fg = dark ? const Color(0xFFECECEE) : const Color(0xFF1D1D1F);
  Get.closeAllSnackbars();
  Get.showSnackbar(
    GetSnackBar(
      icon: Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Icon(icon, size: 18, color: iconColor),
      ),
      shouldIconPulse: false,
      messageText: Text(
        message,
        style: TextStyle(
          color: fg,
          fontSize: 13,
          fontWeight: FontWeight.w500,
          height: 1.3,
        ),
      ),
      backgroundColor: bg,
      borderColor: dark ? const Color(0x1FFFFFFF) : const Color(0x1A000000),
      borderWidth: 1,
      boxShadows: const [
        BoxShadow(
          color: Color(0x40000000),
          blurRadius: 24,
          offset: Offset(0, 8),
        ),
      ],
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      duration: Duration(seconds: kind == ToastKind.error ? 5 : 3),
      margin: const EdgeInsets.only(left: 250, right: 24, bottom: 20),
      borderRadius: 10,
      maxWidth: 460,
      snackPosition: SnackPosition.BOTTOM,
      animationDuration: const Duration(milliseconds: 220),
      forwardAnimationCurve: Curves.easeOutCubic,
    ),
  );
}

Future<bool> confirm({
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  bool destructive = false,
}) async {
  final ok = await Get.dialog<bool>(
    AlertDialog(
      title: Text(
        title,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      content: SizedBox(
        width: 340,
        child: Text(message, style: const TextStyle(fontSize: 13, height: 1.4)),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 20, 18),
      actions: [
        OutlinedButton(
          onPressed: () => Get.back(result: false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: Get.isDarkMode
                      ? const Color(0xFFFF5A50)
                      : const Color(0xFFE0362C),
                )
              : null,
          onPressed: () => Get.back(result: true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok ?? false;
}
