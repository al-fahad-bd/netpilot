import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../core/models/traffic_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';

/// Stacked download/upload bars per day or per month.
class UsageBarChart extends StatelessWidget {
  const UsageBarChart({
    super.key,
    required this.rows,
    this.monthly = false,
    this.height = 240,
  });
  final List<DailyUsage> rows;
  final bool monthly;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (rows.isEmpty) return SizedBox(height: height);
    final peak = rows.map((r) => r.totalBytes).reduce(max).toDouble();
    final maxY = peak <= 0 ? 1.0 : peak * 1.15;
    final barWidth =
        (rows.length <= 7
                ? 28
                : rows.length <= 14
                ? 16
                : 9)
            .toDouble();
    final labelStyle = TextStyle(fontSize: 10, color: c.textMuted);
    final every = rows.length > 14 ? 5 : 1;

    return SizedBox(
      height: height,
      child: BarChart(
        BarChartData(
          maxY: maxY,
          alignment: BarChartAlignment.spaceAround,
          borderData: FlBorderData(show: false),
          gridData: FlGridData(
            drawVerticalLine: false,
            horizontalInterval: maxY / 4,
            getDrawingHorizontalLine: (_) =>
                FlLine(color: c.border, strokeWidth: 1),
          ),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(),
            rightTitles: const AxisTitles(),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 56,
                interval: maxY / 4,
                getTitlesWidget: (v, meta) => SideTitleWidget(
                  meta: meta,
                  child: Text(
                    v == 0 ? '0' : Fmt.bytes(v.round()),
                    style: labelStyle,
                  ),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 22,
                getTitlesWidget: (v, meta) {
                  final i = v.toInt();
                  if (i < 0 ||
                      i >= rows.length ||
                      (i % every != 0 && i != rows.length - 1)) {
                    return const SizedBox();
                  }
                  final d = rows[i].day;
                  return SideTitleWidget(
                    meta: meta,
                    child: Text(
                      monthly ? Fmt.month(d) : Fmt.day(d),
                      style: labelStyle,
                    ),
                  );
                },
              ),
            ),
          ),
          barTouchData: BarTouchData(
            touchTooltipData: BarTouchTooltipData(
              getTooltipColor: (_) => c.card,
              tooltipBorder: BorderSide(color: c.border),
              getTooltipItem: (group, _, rod, _) {
                final r = rows[group.x];
                return BarTooltipItem(
                  '${monthly ? Fmt.month(r.day) : Fmt.day(r.day)}\n',
                  TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.text,
                  ),
                  children: [
                    TextSpan(
                      text: '↓ ${Fmt.bytes(r.downloadedBytes)}\n',
                      style: TextStyle(color: c.download, fontSize: 12),
                    ),
                    TextSpan(
                      text: '↑ ${Fmt.bytes(r.uploadedBytes)}',
                      style: TextStyle(color: c.upload, fontSize: 12),
                    ),
                  ],
                );
              },
            ),
          ),
          barGroups: [
            for (var i = 0; i < rows.length; i++)
              BarChartGroupData(
                x: i,
                barRods: [
                  BarChartRodData(
                    toY: rows[i].totalBytes.toDouble(),
                    width: barWidth,
                    borderRadius: BorderRadius.circular(4),
                    rodStackItems: [
                      BarChartRodStackItem(
                        0,
                        rows[i].downloadedBytes.toDouble(),
                        c.download,
                      ),
                      BarChartRodStackItem(
                        rows[i].downloadedBytes.toDouble(),
                        rows[i].totalBytes.toDouble(),
                        c.upload,
                      ),
                    ],
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Horizontal usage bars per device, largest first.
class DeviceUsageBars extends StatelessWidget {
  const DeviceUsageBars({
    super.key,
    required this.rows,
    this.selectedId,
    this.onTap,
  });
  final List<DeviceUsage> rows;
  final String? selectedId;
  final ValueChanged<String>? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (rows.isEmpty) return const SizedBox();
    final peak = max(1, rows.first.totalBytes);
    final total = rows.fold(0, (s, r) => s + r.totalBytes);
    return Column(
      children: [
        for (final r in rows)
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onTap == null ? null : () => onTap!(r.deviceId),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 170,
                    child: Text(
                      r.name,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodyMedium?.copyWith(
                        fontWeight: r.deviceId == selectedId
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: r.deviceId == selectedId ? c.accent : c.text,
                      ),
                    ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final w = box.maxWidth * r.totalBytes / peak;
                        final dw = r.totalBytes == 0
                            ? 0.0
                            : w * r.downloadedBytes / r.totalBytes;
                        return Row(
                          children: [
                            Container(
                              width: dw,
                              height: 10,
                              decoration: BoxDecoration(
                                color: c.download,
                                borderRadius: const BorderRadius.horizontal(
                                  left: Radius.circular(3),
                                ),
                              ),
                            ),
                            Container(
                              width: max(0, w - dw),
                              height: 10,
                              decoration: BoxDecoration(
                                color: c.upload,
                                borderRadius: const BorderRadius.horizontal(
                                  right: Radius.circular(3),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  SizedBox(
                    width: 120,
                    child: Text(
                      '${Fmt.bytes(r.totalBytes)}  ${total == 0 ? 0 : (100 * r.totalBytes / total).round()}%',
                      textAlign: TextAlign.right,
                      style: context.text.bodySmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
