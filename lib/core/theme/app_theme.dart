import 'package:flutter/material.dart';

/// Semantic colors beyond Material's scheme. Read with `context.colors`.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  final Color canvas;
  final Color sidebar;
  final Color card;
  final Color border;
  final Color subtleFill;
  final Color text;
  final Color textMuted;
  final Color accent;
  final Color download;
  final Color upload;
  final Color success;
  final Color warning;
  final Color danger;
  final Color mock;

  const AppColors({
    required this.canvas,
    required this.sidebar,
    required this.card,
    required this.border,
    required this.subtleFill,
    required this.text,
    required this.textMuted,
    required this.accent,
    required this.download,
    required this.upload,
    required this.success,
    required this.warning,
    required this.danger,
    required this.mock,
  });

  // Neutral, system-like palette: greys carry the layout, one blue accent carries
  // interaction. Status colours are only ever used for small dots and icons.
  static const light = AppColors(
    canvas: Color(0xFFFBFBFC),
    sidebar: Color(0xFFF1F1F3),
    card: Color(0xFFFFFFFF),
    border: Color(0x14000000),
    subtleFill: Color(0x0A000000),
    text: Color(0xFF1D1D1F),
    textMuted: Color(0xFF86868B),
    accent: Color(0xFF007AFF),
    download: Color(0xFF007AFF),
    upload: Color(0xFF14A3B8),
    success: Color(0xFF28A745),
    warning: Color(0xFFD48806),
    danger: Color(0xFFE0362C),
    mock: Color(0xFFD48806),
  );

  static const dark = AppColors(
    canvas: Color(0xFF18181A),
    sidebar: Color(0xFF1F1F22),
    card: Color(0xFF202023),
    border: Color(0x17FFFFFF),
    subtleFill: Color(0x0DFFFFFF),
    text: Color(0xFFECECEE),
    textMuted: Color(0xFF8D8D93),
    accent: Color(0xFF0A84FF),
    download: Color(0xFF0A84FF),
    upload: Color(0xFF4CC4D6),
    success: Color(0xFF32D158),
    warning: Color(0xFFFFAA33),
    danger: Color(0xFFFF5A50),
    mock: Color(0xFFFFAA33),
  );

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      canvas: l(canvas, other.canvas),
      sidebar: l(sidebar, other.sidebar),
      card: l(card, other.card),
      border: l(border, other.border),
      subtleFill: l(subtleFill, other.subtleFill),
      text: l(text, other.text),
      textMuted: l(textMuted, other.textMuted),
      accent: l(accent, other.accent),
      download: l(download, other.download),
      upload: l(upload, other.upload),
      success: l(success, other.success),
      warning: l(warning, other.warning),
      danger: l(danger, other.danger),
      mock: l(mock, other.mock),
    );
  }
}

extension AppColorsX on BuildContext {
  AppColors get colors => Theme.of(this).extension<AppColors>()!;
  TextTheme get text => Theme.of(this).textTheme;
}

abstract final class AppTheme {
  static const radius = 10.0;
  static const controlRadius = 6.0;

  static ThemeData light() => _build(Brightness.light, AppColors.light);
  static ThemeData dark() => _build(Brightness.dark, AppColors.dark);

  static ThemeData _build(Brightness b, AppColors c) {
    final dark = b == Brightness.dark;
    final scheme = ColorScheme.fromSeed(seedColor: c.accent, brightness: b)
        .copyWith(
          primary: c.accent,
          onPrimary: Colors.white,
          surface: c.card,
          onSurface: c.text,
          surfaceTint: Colors.transparent,
          error: c.danger,
          outline: c.border,
          outlineVariant: c.border,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: b,
      colorScheme: scheme,
      scaffoldBackgroundColor: c.canvas,
      extensions: [c],
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: c.subtleFill,
      focusColor: c.accent.withValues(alpha: 0.18),
    );

    final t = base.textTheme.apply(bodyColor: c.text, displayColor: c.text);
    final label = (t.labelLarge ?? const TextStyle()).copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
    );
    final controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(controlRadius),
    );
    return base.copyWith(
      textTheme: t.copyWith(
        headlineSmall: t.headlineSmall?.copyWith(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.4,
        ),
        titleLarge: t.titleLarge?.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
        titleMedium: t.titleMedium?.copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
        ),
        titleSmall: t.titleSmall?.copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          letterSpacing: -0.1,
        ),
        bodyMedium: t.bodyMedium?.copyWith(fontSize: 13, letterSpacing: -0.05),
        bodySmall: t.bodySmall?.copyWith(
          fontSize: 12,
          color: c.textMuted,
          letterSpacing: 0,
          height: 1.35,
        ),
        labelLarge: label,
        labelSmall: t.labelSmall?.copyWith(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: c.textMuted,
          letterSpacing: 0,
        ),
      ),
      dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
      iconTheme: IconThemeData(color: c.textMuted, size: 16),
      cardTheme: CardThemeData(
        color: c.card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: c.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: c.subtleFill,
        hintStyle: TextStyle(color: c.textMuted, fontSize: 13),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(controlRadius),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(controlRadius),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(controlRadius),
          borderSide: BorderSide(
            color: c.accent.withValues(alpha: 0.7),
            width: 2,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.accent,
          foregroundColor: Colors.white,
          disabledBackgroundColor: c.subtleFill,
          disabledForegroundColor: c.textMuted,
          minimumSize: const Size(0, 28),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: controlShape,
          elevation: 0,
          textStyle: label,
        ),
      ),
      // Secondary buttons: a quiet filled surface, like macOS push buttons.
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 28),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          foregroundColor: c.text,
          backgroundColor: dark ? const Color(0x14FFFFFF) : Colors.white,
          disabledForegroundColor: c.textMuted,
          side: BorderSide(
            color: dark ? const Color(0x0FFFFFFF) : const Color(0x1F000000),
          ),
          shape: controlShape,
          textStyle: label,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 28),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          foregroundColor: c.accent,
          shape: controlShape,
          textStyle: label,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: c.textMuted,
          minimumSize: const Size(28, 28),
          padding: const EdgeInsets.all(6),
          iconSize: 16,
          shape: controlShape,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          minimumSize: const WidgetStatePropertyAll(Size(0, 28)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12),
          ),
          textStyle: WidgetStatePropertyAll(label.copyWith(fontSize: 12)),
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? c.text : c.textMuted,
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected)
                ? (dark ? const Color(0x26FFFFFF) : Colors.white)
                : c.subtleFill,
          ),
          side: WidgetStatePropertyAll(BorderSide(color: c.border)),
          shape: WidgetStatePropertyAll(controlShape),
        ),
      ),
      switchTheme: SwitchThemeData(
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        thumbIcon: const WidgetStatePropertyAll(null),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? c.accent
              : (dark ? const Color(0x33FFFFFF) : const Color(0x24000000)),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        side: BorderSide(color: c.textMuted.withValues(alpha: 0.6)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: dark ? const Color(0xFF26262A) : Colors.white,
        elevation: 24,
        shadowColor: Colors.black54,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: c.border),
        ),
        titleTextStyle: t.titleLarge?.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: dark ? const Color(0xFF2A2A2E) : Colors.white,
        elevation: 12,
        shadowColor: Colors.black45,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: c.border),
        ),
        textStyle: TextStyle(fontSize: 13, color: c.text),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 600),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        textStyle: TextStyle(fontSize: 12, color: c.text),
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF2C2C30) : Colors.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: c.border),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 10,
              offset: Offset(0, 3),
            ),
          ],
        ),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 3,
        activeTrackColor: c.accent,
        inactiveTrackColor: dark
            ? const Color(0x24FFFFFF)
            : const Color(0x1A000000),
        thumbColor: Colors.white,
        overlayShape: SliderComponentShape.noOverlay,
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 7,
          elevation: 1.5,
          pressedElevation: 2,
        ),
        tickMarkShape: SliderTickMarkShape.noTickMark,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: c.textMuted,
        strokeWidth: 2,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(6),
        radius: const Radius.circular(3),
        thumbColor: WidgetStatePropertyAll(c.textMuted.withValues(alpha: 0.4)),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
