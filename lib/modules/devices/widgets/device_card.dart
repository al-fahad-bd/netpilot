import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../../core/models/device_model.dart';
import '../../../core/services/hotspot_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/feedback.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/indicators.dart';
import '../../../core/widgets/limit_selector.dart';
import '../controllers/devices_controller.dart';

/// Device management card. Limit edits are a local draft until "Apply".
class DeviceCard extends StatefulWidget {
  const DeviceCard({super.key, required this.device});
  final DeviceModel device;

  @override
  State<DeviceCard> createState() => _DeviceCardState();
}

class _DeviceCardState extends State<DeviceCard> {
  late int _down;
  late int _up;

  DevicesController get _ctrl => Get.find();
  DeviceModel get d => widget.device;

  @override
  void initState() {
    super.initState();
    _resetDraft();
  }

  @override
  void didUpdateWidget(DeviceCard old) {
    super.didUpdateWidget(old);
    // Follow applied values unless the user has unsaved edits.
    final appliedChanged =
        old.device.effectiveDownloadLimitBps != d.effectiveDownloadLimitBps ||
        old.device.effectiveUploadLimitBps != d.effectiveUploadLimitBps;
    if (appliedChanged && !_dirtyAgainst(old.device)) _resetDraft();
  }

  void _resetDraft() {
    _down = d.effectiveDownloadLimitBps;
    _up = d.effectiveUploadLimitBps;
  }

  bool _dirtyAgainst(DeviceModel m) =>
      _down != m.effectiveDownloadLimitBps || _up != m.effectiveUploadLimitBps;
  bool get _dirty => _dirtyAgainst(d);
  bool get _busy => d.policyState == PolicyState.pending || !_canEnforce;

  /// The backend cannot change policies (e.g. helper not installed).
  bool get _canEnforce =>
      Get.find<HotspotService>().capabilities.value?.available ?? false;

  /// Active schedule and global-budget share, when either shapes this device.
  String? _policyNote() {
    final parts = <String>[
      if (d.scheduleActive)
        d.scheduleBlocked
            ? 'Schedule active: internet blocked'
            : 'Schedule active: ↓ ${Fmt.limit(d.scheduleDownloadBps)} ↑ ${Fmt.limit(d.scheduleUploadBps)} '
                  '(replaces the limit below)',
      if (d.budgetDownloadBps != null || d.budgetUploadBps != null)
        'Budget share: ↓ ${d.budgetDownloadBps == null ? '—' : Fmt.limit(d.budgetDownloadBps!)} '
            '↑ ${d.budgetUploadBps == null ? '—' : Fmt.limit(d.budgetUploadBps!)}',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (statusLabel, statusTone) = d.isBlocked
        ? ('Blocked', Tone.danger)
        : d.scheduleBlocked
        ? ('Blocked by schedule', Tone.danger)
        : d.isConnected
        ? ('Online', Tone.success)
        : ('Offline', Tone.neutral);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(AppTheme.radius),
        border: Border.all(
          color: _dirty ? c.accent.withValues(alpha: 0.6) : c.border,
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              DeviceAvatar(d, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            d.displayName,
                            style: context.text.titleMedium,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (d.isTrusted) ...[
                          const SizedBox(width: 6),
                          Tooltip(
                            message: 'Trusted (label only, limits still apply)',
                            child: Icon(
                              Icons.verified_user_rounded,
                              size: 14,
                              color: c.success,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        d.ipAddress ?? 'no IPv4',
                        if (d.name != null && d.hostname != null) d.hostname!,
                      ].join(' · '),
                      style: context.text.bodySmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              StatusPill(statusLabel, tone: statusTone),
              _menu(context),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Flexible(
                child: Text(
                  d.macAddress ?? '—',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (d.hasRandomizedMac) ...[
                const SizedBox(width: 6),
                Tooltip(
                  message: 'Private Wi-Fi address. If the device rotates it, it shows up as a new device.',
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: c.border),
                    ),
                    child: Text('Private', style: context.text.labelSmall),
                  ),
                ),
              ],
              const Spacer(flex: 100),
              if (d.ipv6Addresses.isNotEmpty)
                Tooltip(
                  message: d.ipv6Addresses.join('\n'),
                  child: Text(
                    '+${d.ipv6Addresses.length} IPv6',
                    style: context.text.bodySmall,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: c.subtleFill,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Row(
              children: [
                Expanded(
                  child: RateLabel(
                    download: true,
                    text: d.statsAvailable
                        ? Fmt.rate(d.currentDownloadBps)
                        : '—',
                    fontSize: 14,
                  ),
                ),
                Expanded(
                  child: RateLabel(
                    download: false,
                    text: d.statsAvailable ? Fmt.rate(d.currentUploadBps) : '—',
                    fontSize: 14,
                  ),
                ),
                // Constrained so long status text wraps instead of overflowing the card.
                Flexible(
                  flex: 2,
                  child: Builder(
                    builder: (context) {
                      final status = !d.isConnected
                          ? 'Seen ${Fmt.ago(d.lastSeen)}'
                          : d.statsAvailable
                          ? 'Today ${Fmt.bytes(d.totalDownloadedBytes + d.totalUploadedBytes)}'
                          : _canEnforce
                          ? 'Rates shown once limited, blocked, scheduled or under a budget'
                          : 'Per-device stats need the service';
                      return Tooltip(
                        message: status,
                        child: Text(
                          status,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: context.text.bodySmall,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          if (_policyNote() case final note?) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  d.scheduleActive
                      ? Icons.schedule_rounded
                      : Icons.pie_chart_outline_rounded,
                  size: 13,
                  color: c.accent,
                ),
                const SizedBox(width: 6),
                Expanded(child: Text(note, style: context.text.bodySmall)),
              ],
            ),
          ],
          const SizedBox(height: 14),
          LimitSelector(
            label: 'Download',
            download: true,
            value: _down,
            enabled: !_busy,
            onChanged: (v) => setState(() => _down = v),
          ),
          const SizedBox(height: 6),
          LimitSelector(
            label: 'Upload',
            download: false,
            value: _up,
            enabled: !_busy,
            onChanged: (v) => setState(() => _up = v),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 7),
                child: PolicyBadge(d),
              ),
              const SizedBox(width: 8),
              Expanded(
                // Wraps to a second line on narrow cards instead of overflowing.
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (_dirty)
                      TextButton(
                        onPressed: _busy ? null : () => setState(_resetDraft),
                        child: const Text('Revert'),
                      )
                    else if (d.isLimited)
                      TextButton(
                        onPressed: _busy ? null : () => _ctrl.removeLimits(d),
                        child: const Text('Remove limit'),
                      ),
                    FilledButton(
                      onPressed: _dirty && !_busy
                          ? () => _ctrl.applyLimits(d, _down, _up)
                          : null,
                      child: const Text('Apply'),
                    ),
                    OutlinedButton(
                      onPressed: _busy ? null : () => _ctrl.toggleBlock(d),
                      style: d.isBlocked
                          ? null
                          : OutlinedButton.styleFrom(foregroundColor: c.danger),
                      child: Text(d.isBlocked ? 'Unblock' : 'Block'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _menu(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'More',
      icon: Icon(
        Icons.more_horiz_rounded,
        size: 18,
        color: context.colors.textMuted,
      ),
      position: PopupMenuPosition.under,
      onSelected: (v) {
        switch (v) {
          case 'rename':
            _ctrl.rename(d);
          case 'trust':
            _ctrl.toggleTrusted(d);
          case 'usage':
            _ctrl.viewUsage(d);
          case 'copy':
            Clipboard.setData(ClipboardData(text: d.macAddress ?? ''));
            showToast('MAC address copied');
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: 'rename',
          height: 34,
          child: Text('Rename…'),
        ),
        PopupMenuItem(
          value: 'trust',
          height: 34,
          child: Text(d.isTrusted ? 'Remove trusted label' : 'Mark as trusted'),
        ),
        const PopupMenuItem(
          value: 'usage',
          height: 34,
          child: Text('View usage'),
        ),
        const PopupMenuItem(
          value: 'copy',
          height: 34,
          child: Text('Copy MAC address'),
        ),
      ],
    );
  }
}
