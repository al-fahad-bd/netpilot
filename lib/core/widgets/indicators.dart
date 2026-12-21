import 'package:flutter/material.dart';

import '../models/device_model.dart';
import '../theme/app_theme.dart';

enum Tone { success, warning, danger, neutral, accent, mock }

Color toneColor(BuildContext context, Tone t) {
  final c = context.colors;
  return switch (t) {
    Tone.success => c.success,
    Tone.warning => c.warning,
    Tone.danger => c.danger,
    Tone.neutral => c.textMuted,
    Tone.accent => c.accent,
    Tone.mock => c.mock,
  };
}

/// Status as a small coloured dot (or icon) and a label. No tinted background:
/// colour is kept to the dot so screens with many statuses stay calm.
class StatusPill extends StatelessWidget {
  const StatusPill(
    this.label, {
    super.key,
    this.tone = Tone.neutral,
    this.dot = true,
    this.icon,
  });

  final String label;
  final Tone tone;
  final bool dot;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = toneColor(context, tone);
    final textColor = switch (tone) {
      Tone.neutral => c.textMuted,
      Tone.danger => c.danger,
      _ => c.text,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null)
          Icon(icon, size: 13, color: color)
        else if (dot)
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        if (icon != null || dot) const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: textColor,
            ),
          ),
        ),
      ],
    );
  }
}

class PolicyBadge extends StatelessWidget {
  const PolicyBadge(this.device, {super.key});
  final DeviceModel device;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = switch (device.policyState) {
      PolicyState.none => ('No policy', Tone.neutral),
      PolicyState.pending => ('Applying…', Tone.accent),
      PolicyState.verified => ('Active', Tone.success),
      PolicyState.failed => ('Failed', Tone.danger),
      PolicyState.simulated => ('Simulated', Tone.mock),
      PolicyState.unverified => ('Unconfirmed', Tone.warning),
    };
    final pill = StatusPill(label, tone: tone);
    final tip = switch (device.policyState) {
      PolicyState.simulated =>
        'Mock backend: accepted but not enforced on the network.',
      PolicyState.failed =>
        device.policyError ??
            'The background service could not apply this policy.',
      PolicyState.verified => 'Enforced. The firewall rules, pipes and address table match this policy.',
      PolicyState.unverified =>
        'Saved, but the system could not confirm it is fully in effect'
            '${device.policyError != null ? ': ${device.policyError}' : '. Is the background service running?'}',
      _ => null,
    };
    return tip == null ? pill : Tooltip(message: tip, child: pill);
  }
}

/// A figure with a label, used on the dashboard and analytics.
class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.color,
    this.caption,
  });

  final String label;
  final String value;
  final IconData icon;

  /// Accent for the small icon only.
  final Color? color;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(AppTheme.radius),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: color ?? c.textMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: context.text.bodySmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.6,
              color: c.text,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (caption != null) ...[
            const SizedBox(height: 2),
            Text(
              caption!,
              style: context.text.labelSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}

/// Rounded-square device icon chosen from the hostname.
class DeviceAvatar extends StatelessWidget {
  const DeviceAvatar(this.device, {super.key, this.size = 36});
  final DeviceModel device;
  final double size;

  static IconData iconFor(DeviceModel d) {
    final h = '${d.name ?? ''} ${d.hostname ?? ''}'.toLowerCase();
    if (h.contains('iphone') ||
        h.contains('pixel') ||
        h.contains('android') ||
        h.contains('redmi') ||
        h.contains('poco') ||
        h.contains('galaxy')) {
      return Icons.smartphone_rounded;
    }
    if (h.contains('ipad') || h.contains('tab')) {
      return Icons.tablet_mac_rounded;
    }
    if (h.contains('watch')) return Icons.watch_rounded;
    if (h.contains('mac') ||
        h.contains('book') ||
        h.contains('thinkpad') ||
        h.contains('laptop') ||
        h.contains('pc')) {
      return Icons.laptop_mac_rounded;
    }
    return Icons.devices_other_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final tint = device.isBlocked
        ? c.danger
        : device.isConnected
        ? c.text
        : c.textMuted;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.subtleFill,
        borderRadius: BorderRadius.circular(size * 0.26),
        border: Border.all(color: c.border),
      ),
      child: Icon(
        iconFor(device),
        size: size * 0.48,
        color: tint.withValues(alpha: 0.85),
      ),
    );
  }
}

/// Arrow + rate, colored for direction.
class RateLabel extends StatelessWidget {
  const RateLabel({
    super.key,
    required this.download,
    required this.text,
    this.fontSize = 13,
  });
  final bool download;
  final String text;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final c = download ? context.colors.download : context.colors.upload;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          download ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
          size: fontSize - 1,
          color: c,
        ),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w500,
              color: context.colors.text,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
  });
  final IconData icon;
  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: Column(
        children: [
          Icon(
            icon,
            size: 26,
            color: context.colors.textMuted.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 10),
          Text(title, style: context.text.titleMedium),
          if (message != null) ...[
            const SizedBox(height: 4),
            Text(
              message!,
              style: context.text.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }
}

/// Inline notice for unsupported / not-yet-available features.
class Notice extends StatelessWidget {
  const Notice(
    this.message, {
    super.key,
    this.tone = Tone.warning,
    this.icon = Icons.info_outline_rounded,
  });
  final String message;
  final Tone tone;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final color = toneColor(context, tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: context.colors.subtleFill,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.colors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                color: context.colors.text,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
