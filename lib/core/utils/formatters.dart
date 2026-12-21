import 'package:intl/intl.dart';

/// Network rates are decimal bits per second: 1 Mbps = 1,000,000 bit/s.
/// Data volumes are decimal bytes (1 MB = 1,000,000 B), matching macOS.
abstract final class Fmt {
  static String rate(int bps) {
    if (bps <= 0) return '0 Kbps';
    if (bps >= 1000000) {
      final v = bps / 1e6;
      return '${v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)} Mbps';
    }
    return '${(bps / 1e3).toStringAsFixed(0)} Kbps';
  }

  /// For limits, where 0 means "no limit".
  static String limit(int bps) => bps <= 0 ? 'Unlimited' : rate(bps);

  static String bytes(int b) {
    if (b >= 1e12) return '${(b / 1e12).toStringAsFixed(2)} TB';
    if (b >= 1e9) return '${(b / 1e9).toStringAsFixed(2)} GB';
    if (b >= 1e6) return '${(b / 1e6).toStringAsFixed(1)} MB';
    if (b >= 1e3) return '${(b / 1e3).toStringAsFixed(0)} KB';
    return '$b B';
  }

  static String ago(DateTime? t) {
    if (t == null) return 'never';
    final d = DateTime.now().difference(t);
    if (d.inSeconds < 60) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return DateFormat.MMMd().format(t);
  }

  static String time(DateTime t) => DateFormat.Hms().format(t);
  static String day(DateTime t) => DateFormat.MMMd().format(t);
  static String month(DateTime t) => DateFormat.MMM().format(t);
}

/// Preset limits from the PRD (§4.4). 0 = unlimited.
const List<int> kLimitPresetsBps = [
  0,
  256000,
  512000,
  1000000,
  2000000,
  3000000,
  5000000,
  10000000,
  20000000,
];

/// dummynet minimum / 32-bit maximum, mirrored from HotspotCore.Bandwidth.
const int kMinLimitBps = 8000;
const int kMaxLimitBps = 4000000000;

/// Parses user input in Mbps ("2.5" -> 2,500,000). Returns null if invalid.
int? parseMbps(String text) {
  final v = double.tryParse(text.trim());
  if (v == null || v.isNaN || v <= 0) return null;
  final bps = (v * 1e6).round();
  if (bps < kMinLimitBps || bps > kMaxLimitBps) return null;
  return bps;
}
