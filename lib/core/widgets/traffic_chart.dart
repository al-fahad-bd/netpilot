import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../models/traffic_models.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// Live download/upload throughput over a fixed recent window.
///
/// The y-axis follows the busiest moment on screen (rounded to readable steps),
/// so slow traffic still fills the plot instead of hugging the baseline.
class TrafficChart extends StatelessWidget {
  const TrafficChart({
    super.key,
    required this.samples,
    this.height = 240,
    this.showDownload = true,
    this.showUpload = true,
    this.window = const Duration(seconds: 60),
  });

  final List<TrafficSample> samples;
  final double height;
  final bool showDownload;
  final bool showUpload;

  /// How much recent history is drawn. Shorter = wider gaps between points.
  final Duration window;

  /// Smallest top of the scale, so an idle hotspot doesn't magnify noise.
  static const minScaleBps = 100000;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (samples.length < 2) {
      return SizedBox(
        height: height,
        child: Center(
          child: Text('Collecting samples…', style: context.text.bodySmall),
        ),
      );
    }
    final end = samples.last.time;
    final windowSec = window.inMilliseconds / 1000;
    final visible = samples
        .where((s) => end.difference(s.time) <= window)
        .toList();
    // x = seconds relative to now (negative = past), always spanning the full window.
    double x(TrafficSample s) => -end.difference(s.time).inMilliseconds / 1000;

    var peak = 0;
    for (final s in visible) {
      if (showDownload) peak = max(peak, s.downloadBps);
      if (showUpload) peak = max(peak, s.uploadBps);
    }
    final step = _niceStep(max(peak, minScaleBps) * 1.1 / 4);
    final maxY = step * 4;

    LineChartBarData line(Color color, int Function(TrafficSample) v) =>
        LineChartBarData(
          spots: [for (final s in visible) FlSpot(x(s), v(s).toDouble())],
          isCurved: true,
          curveSmoothness: 0.3,
          preventCurveOverShooting: true,
          color: color,
          barWidth: 2,
          isStrokeCapRound: true,
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(
            show: true,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                color.withValues(alpha: 0.28),
                color.withValues(alpha: 0.02),
              ],
            ),
          ),
        );

    final labelStyle = TextStyle(
      fontSize: 11,
      color: c.textMuted,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final timeStep = windowSec / 4;

    return SizedBox(
      height: height,
      child: LineChart(
        duration: Duration.zero,
        LineChartData(
          minY: 0,
          maxY: maxY,
          minX: -windowSec,
          maxX: 0,
          clipData: const FlClipData.all(),
          borderData: FlBorderData(
            show: true,
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          gridData: FlGridData(
            drawVerticalLine: true,
            horizontalInterval: step,
            verticalInterval: timeStep,
            getDrawingHorizontalLine: (_) =>
                FlLine(color: c.border, strokeWidth: 1),
            getDrawingVerticalLine: (_) => FlLine(
              color: c.border.withValues(alpha: 0.5),
              strokeWidth: 1,
              dashArray: const [3, 4],
            ),
          ),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(),
            leftTitles: const AxisTitles(),
            rightTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 72,
                interval: step,
                getTitlesWidget: (v, meta) => v > maxY + 1
                    ? const SizedBox()
                    : SideTitleWidget(
                        meta: meta,
                        space: 10,
                        child: Text(
                          v == 0 ? '0' : Fmt.rate(v.round()),
                          style: labelStyle,
                        ),
                      ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 24,
                interval: timeStep,
                getTitlesWidget: (v, meta) => SideTitleWidget(
                  meta: meta,
                  space: 6,
                  child: Text(
                    v.round() == 0 ? 'now' : '${(-v).round()}s',
                    style: labelStyle,
                  ),
                ),
              ),
            ),
          ),
          lineTouchData: LineTouchData(
            touchSpotThreshold: 40,
            getTouchedSpotIndicator: (bar, indexes) => [
              for (final _ in indexes)
                TouchedSpotIndicatorData(
                  FlLine(
                    color: c.textMuted.withValues(alpha: 0.5),
                    strokeWidth: 1,
                  ),
                  FlDotData(
                    getDotPainter: (spot, _, bar, _) => FlDotCirclePainter(
                      radius: 3.5,
                      color: bar.color ?? c.accent,
                      strokeWidth: 2,
                      strokeColor: c.card,
                    ),
                  ),
                ),
            ],
            touchTooltipData: LineTouchTooltipData(
              getTooltipColor: (_) => c.card,
              tooltipBorder: BorderSide(color: c.border),
              tooltipBorderRadius: BorderRadius.circular(6),
              tooltipPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 6,
              ),
              fitInsideHorizontally: true,
              fitInsideVertically: true,
              getTooltipItems: (spots) => [
                for (final (i, s) in spots.indexed)
                  LineTooltipItem(
                    '${i == 0 ? '${s.x.round() == 0 ? 'now' : '${(-s.x).round()}s ago'}\n' : ''}'
                    '${s.bar.color == c.download && showDownload ? '↓' : '↑'} ${Fmt.rate(s.y.round())}',
                    TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.text,
                      height: 1.4,
                    ),
                  ),
              ],
            ),
          ),
          lineBarsData: [
            if (showDownload) line(c.download, (s) => s.downloadBps),
            if (showUpload) line(c.upload, (s) => s.uploadBps),
          ],
        ),
      ),
    );
  }

  /// Rounds a raw step up to 1, 2, 2.5 or 5 × 10ⁿ bits/s, so labels read cleanly.
  static double _niceStep(double v) {
    final mag = pow(10, (log(v) / ln10).floor()).toDouble();
    for (final m in [1, 2, 2.5, 5, 10]) {
      if (m * mag >= v) return m * mag;
    }
    return 10 * mag;
  }
}

class ChartLegend extends StatelessWidget {
  const ChartLegend({super.key, required this.items, this.values});
  final List<(String, Color)> items;

  /// Optional current value shown after each label, e.g. "1.2 Mbps".
  final List<String>? values;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, (label, color)) in items.indexed) ...[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 6),
          Text(label, style: context.text.bodySmall),
          if (values != null && i < values!.length) ...[
            const SizedBox(width: 6),
            Text(
              values![i],
              style: context.text.bodySmall?.copyWith(
                color: context.colors.text,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
          if (i < items.length - 1) const SizedBox(width: 16),
        ],
      ],
    );
  }
}
