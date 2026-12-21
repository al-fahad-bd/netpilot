import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// Picks a bandwidth limit from the PRD presets, or a custom value in Mbps.
/// Value is bits per second; 0 = unlimited.
class LimitSelector extends StatelessWidget {
  const LimitSelector({
    super.key,
    required this.label,
    required this.download,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final String label;
  final bool download;
  final int value;
  final ValueChanged<int> onChanged;
  final bool enabled;

  static const _custom = -1;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = download ? c.download : c.upload;
    final items = [...kLimitPresetsBps];
    if (!items.contains(value)) items.add(value);
    items.sort(
      (a, b) => a == 0
          ? -1
          : b == 0
          ? 1
          : a.compareTo(b),
    );

    // Slider position over the preset list (unlimited sits at the far right).
    final steps = kLimitPresetsBps.where((v) => v > 0).toList();
    final idx = value == 0
        ? steps.length.toDouble()
        : _nearest(steps, value).toDouble();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              download
                  ? Icons.arrow_downward_rounded
                  : Icons.arrow_upward_rounded,
              size: 12,
              color: color,
            ),
            const SizedBox(width: 5),
            Text(label, style: context.text.bodySmall),
            const Spacer(),
            PopupMenuButton<int>(
              enabled: enabled,
              tooltip: 'Choose limit',
              position: PopupMenuPosition.under,
              onSelected: (v) =>
                  v == _custom ? _askCustom(context) : onChanged(v),
              itemBuilder: (_) => [
                for (final v in items)
                  PopupMenuItem(
                    value: v,
                    height: 32,
                    child: Text(Fmt.limit(v)),
                  ),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: _custom,
                  height: 32,
                  child: Text('Custom…'),
                ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      Fmt.limit(value),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: enabled ? c.text : c.textMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.unfold_more_rounded,
                      size: 13,
                      color: c.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: enabled
                ? color
                : c.textMuted.withValues(alpha: 0.4),
            disabledActiveTrackColor: c.textMuted.withValues(alpha: 0.35),
            disabledInactiveTrackColor: c.subtleFill,
            disabledThumbColor: c.card,
          ),
          child: Slider(
            value: idx,
            min: 0,
            max: steps.length.toDouble(),
            divisions: steps.length,
            onChanged: enabled
                ? (v) => onChanged(
                    v.round() >= steps.length ? 0 : steps[v.round()],
                  )
                : null,
          ),
        ),
      ],
    );
  }

  static int _nearest(List<int> steps, int v) {
    var best = 0;
    for (var i = 0; i < steps.length; i++) {
      if ((steps[i] - v).abs() < (steps[best] - v).abs()) best = i;
    }
    return best;
  }

  Future<void> _askCustom(BuildContext context) async {
    final ctrl = TextEditingController(
      text: value > 0 ? (value / 1e6).toString() : '',
    );
    String? error;
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          void submit() {
            final bps = parseMbps(ctrl.text);
            if (bps == null) {
              setState(() => error = 'Enter 0.008 – 4000 Mbps');
            } else {
              Navigator.of(ctx).pop(bps);
            }
          }

          return AlertDialog(
            title: Text('Custom $label limit', style: ctx.text.titleLarge),
            content: SizedBox(
              width: 280,
              child: TextField(
                controller: ctrl,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  suffixText: 'Mbps',
                  errorText: error,
                  helperText: 'Megabits per second, not MB/s',
                ),
                onSubmitted: (_) => submit(),
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(onPressed: submit, child: const Text('Set')),
            ],
          );
        },
      ),
    );
    if (result != null) onChanged(result);
  }
}
