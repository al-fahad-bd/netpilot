import 'package:flutter/material.dart';

import '../../../core/models/device_model.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/indicators.dart';

class DeviceActivityHeader extends StatelessWidget {
  const DeviceActivityHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.text.labelSmall;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          const SizedBox(width: 42),
          Expanded(flex: 3, child: Text('Device', style: s)),
          Expanded(flex: 2, child: Text('Download', style: s)),
          Expanded(flex: 2, child: Text('Upload', style: s)),
          Expanded(flex: 3, child: Text('Limit ↓ / ↑', style: s)),
          SizedBox(width: 96, child: Text('Policy', style: s)),
        ],
      ),
    );
  }
}

class DeviceActivityRow extends StatelessWidget {
  const DeviceActivityRow({super.key, required this.device});
  final DeviceModel device;

  @override
  Widget build(BuildContext context) {
    final d = device;
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          DeviceAvatar(d, size: 30),
          const SizedBox(width: 12),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  d.displayName,
                  style: context.text.titleSmall,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(d.ipAddress ?? '—', style: context.text.labelSmall),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: RateLabel(
              download: true,
              text: d.statsAvailable ? Fmt.rate(d.currentDownloadBps) : '—',
            ),
          ),
          Expanded(
            flex: 2,
            child: RateLabel(
              download: false,
              text: d.statsAvailable ? Fmt.rate(d.currentUploadBps) : '—',
            ),
          ),
          Expanded(
            flex: 3,
            child: d.isBlocked
                ? const Align(
                    alignment: Alignment.centerLeft,
                    child: StatusPill('Blocked', tone: Tone.danger),
                  )
                : Text(
                    d.limitEnabled
                        ? '${Fmt.limit(d.downloadLimitBps)} / ${Fmt.limit(d.uploadLimitBps)}'
                        : 'Unlimited',
                    style: context.text.bodyMedium?.copyWith(
                      color: d.limitEnabled ? c.text : c.textMuted,
                    ),
                  ),
          ),
          SizedBox(
            width: 96,
            child: Align(
              alignment: Alignment.centerLeft,
              child: PolicyBadge(d),
            ),
          ),
        ],
      ),
    );
  }
}
