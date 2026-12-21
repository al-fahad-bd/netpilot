import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../core/models/network_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/indicators.dart';
import '../../../core/widgets/limit_selector.dart';
import '../../../core/widgets/panel.dart';
import '../controllers/bandwidth_controller.dart';

class BandwidthView extends GetView<BandwidthController> {
  const BandwidthView({super.key});

  @override
  Widget build(BuildContext context) {
    return PageScaffold(
      title: 'Bandwidth Control',
      actions: [
        FilledButton.icon(
          onPressed: controller.editDevices,
          icon: const Icon(Icons.tune_rounded, size: 16),
          label: const Text('Edit device limits'),
        ),
      ],
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth > 900;
            final left = _GlobalBudget(controller: controller);
            final right = Obx(
              () => _BackendStatus(caps: controller.svc.capabilities.value),
            );
            return wide
                ? IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: left),
                        const SizedBox(width: 16),
                        Expanded(child: right),
                      ],
                    ),
                  )
                : Column(children: [left, const SizedBox(height: 16), right]);
          },
        ),
        Panel(
          title: 'Active policies',
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Obx(() {
            final list = controller.policies;
            if (list.isEmpty) {
              return const EmptyState(
                icon: Icons.all_inclusive_rounded,
                title: 'No policies',
                message: 'Every device is unlimited. Set limits from the Devices screen.',
              );
            }
            final s = context.text.labelSmall;
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Expanded(flex: 3, child: Text('Device', style: s)),
                      Expanded(flex: 2, child: Text('Download', style: s)),
                      Expanded(flex: 2, child: Text('Upload', style: s)),
                      Expanded(flex: 2, child: Text('Status', style: s)),
                      const SizedBox(width: 90),
                    ],
                  ),
                ),
                for (final d in list)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: context.colors.border),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: Row(
                            children: [
                              DeviceAvatar(d, size: 28),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(
                                  d.displayName,
                                  style: context.text.titleSmall,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: d.isBlocked
                              ? const Align(
                                  alignment: Alignment.centerLeft,
                                  child: StatusPill(
                                    'Blocked',
                                    tone: Tone.danger,
                                  ),
                                )
                              : RateLabel(
                                  download: true,
                                  text: Fmt.limit(d.effectiveDownloadLimitBps),
                                ),
                        ),
                        Expanded(
                          flex: 2,
                          child: d.isBlocked
                              ? const SizedBox()
                              : RateLabel(
                                  download: false,
                                  text: Fmt.limit(d.effectiveUploadLimitBps),
                                ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: PolicyBadge(d),
                          ),
                        ),
                        SizedBox(
                          width: 90,
                          child: TextButton(
                            onPressed: () => controller.clearPolicy(d),
                            child: const Text('Clear'),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          }),
        ),
      ],
    );
  }
}

class _GlobalBudget extends StatelessWidget {
  const _GlobalBudget({required this.controller});
  final BandwidthController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final supported = controller.globalSupported;
      final b = controller.budget.value;
      final saving = controller.saving.value;
      final down = controller.draftDownBps.value,
          up = controller.draftUpBps.value;
      final (pill, tone) = !b.active
          ? ('Off', Tone.neutral)
          : controller.simulated
          ? ('Simulated', Tone.mock)
          : b.enforced
          ? ('Enforced', Tone.success)
          : ('Not enforced', Tone.warning);
      return Panel(
        title: 'Global budget',
        subtitle: 'One cap shared by every client',
        trailing: StatusPill(pill, tone: tone),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!supported) ...[
              const Notice(
                'The background service is not running. Install and approve it in Settings, '
                'then set a budget here. It keeps working while this app is closed.',
              ),
              const SizedBox(height: 14),
            ],
            LimitSelector(
              label: 'Download budget',
              download: true,
              value: down,
              enabled: supported && !saving,
              onChanged: controller.setDraftDown,
            ),
            const SizedBox(height: 6),
            LimitSelector(
              label: 'Upload budget',
              download: false,
              value: up,
              enabled: supported && !saving,
              onChanged: controller.setDraftUp,
            ),
            const SizedBox(height: 12),
            if (b.active) ...[
              Text(
                'Handed out ↓ ${Fmt.limit(b.allocatedDownloadBps)} of ${Fmt.limit(b.downloadBps)} · '
                '↑ ${Fmt.limit(b.allocatedUploadBps)} of ${Fmt.limit(b.uploadBps)} '
                'across ${b.coveredClients} client${b.coveredClients == 1 ? '' : 's'}. '
                'Shares follow demand.',
                style: context.text.bodySmall,
              ),
              for (final p in b.problems)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '• $p',
                    style: context.text.bodySmall?.copyWith(
                      color: context.colors.warning,
                    ),
                  ),
                ),
            ] else
              Text(
                'Per-device limits currently allocate ${Fmt.limit(controller.allocatedDown)} down / '
                '${Fmt.limit(controller.allocatedUp)} up.',
                style: context.text.bodySmall,
              ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (b.active)
                  TextButton(
                    onPressed: supported && !saving
                        ? controller.turnOffBudget
                        : null,
                    child: const Text('Turn off'),
                  ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: supported && !saving && controller.dirty
                      ? controller.applyBudget
                      : null,
                  child: Text(
                    saving
                        ? 'Applying…'
                        : b.active
                        ? 'Update budget'
                        : 'Apply budget',
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    });
  }
}

class _BackendStatus extends StatelessWidget {
  const _BackendStatus({required this.caps});
  final ShaperCapabilities? caps;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (caps == null) {
      return const Panel(
        title: 'Enforcement',
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final k = caps!;
    final notes = k.available && !k.isSimulated
        ? k.notes.where((n) => n.startsWith('Last background error')).toList()
        : k.notes;
    Widget cap(String label, bool ok) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_rounded : Icons.close_rounded,
            size: 14,
            color: ok ? c.success : c.textMuted,
          ),
          const SizedBox(width: 8),
          Text(label, style: context.text.bodyMedium),
        ],
      ),
    );
    return Panel(
      title: 'Enforcement',
      subtitle: k.backendName,
      trailing: StatusPill(
        k.isSimulated
            ? 'Simulated'
            : k.available
            ? 'Available'
            : 'Unavailable',
        tone: k.isSimulated
            ? Tone.mock
            : k.available
            ? Tone.success
            : Tone.danger,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          cap('Per-device download limits', k.supportsDownloadLimit),
          cap('Per-device upload limits', k.supportsUploadLimit),
          cap('Device blocking', k.supportsBlocking),
          cap('Global budget', k.supportsGlobalBudget),
          cap('Scheduled policies', k.supportsScheduling),
          // While enforcing, the explanations are noise; keep only problems.
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final n in notes)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  n,
                  style: context.text.labelSmall?.copyWith(
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
