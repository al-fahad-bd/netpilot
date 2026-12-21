import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../core/models/network_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/indicators.dart';
import '../../../core/widgets/panel.dart';
import '../controllers/settings_controller.dart';

class SettingsView extends GetView<SettingsController> {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final s = controller.settings;
    final svc = controller.svc;
    return PageScaffold(
      title: 'Settings',
      children: [
        Panel(
          title: 'Internet Sharing',
          child: Obx(() {
            final st = svc.status.value;
            return Column(
              children: [
                _Row(
                  'Status',
                  trailing: StatusPill(
                    st.internetSharingEnabled ? 'Active' : 'Not active',
                    tone: st.internetSharingEnabled
                        ? Tone.success
                        : Tone.danger,
                  ),
                ),
                _Row('Upstream interface', value: st.upstreamInterface ?? '—'),
                _Row('Hotspot interface', value: st.lanInterface ?? '—'),
                _Row('Subnet', value: st.subnet ?? '—'),
                _Row('Gateway', value: st.gateway ?? '—', last: true),
              ],
            );
          }),
        ),
        Panel(
          title: 'Network interfaces',
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Obx(
            () => Column(
              children: [
                for (final i in svc.interfaces)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: context.colors.border),
                      ),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 90,
                          child: Text(i.name, style: context.text.titleSmall),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(i.role, style: context.text.bodyMedium),
                              Text(
                                [
                                  i.macAddress ?? '',
                                  ...i.addresses,
                                ].where((x) => x.isNotEmpty).join(' · '),
                                style: context.text.bodySmall,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '↓ ${Fmt.bytes(i.bytesIn)}   ↑ ${Fmt.bytes(i.bytesOut)}',
                          style: context.text.bodySmall,
                        ),
                        const SizedBox(width: 12),
                        StatusPill(
                          i.isUp ? 'Up' : 'Down',
                          tone: i.isUp ? Tone.success : Tone.neutral,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        Panel(
          title: 'Background service',
          subtitle: 'Keeps limits in effect while the app is closed',
          child: Obx(
            () => _ServiceSection(
              controller,
              controller.svc.service.value,
              busy: controller.serviceBusy.value,
              launchAtLogin: controller.settings.launchAtLogin.value,
            ),
          ),
        ),
        Panel(
          title: 'Data & logging',
          subtitle: 'Recorded every 15 minutes',
          child: Obx(
            () => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Row(
                  'Traffic history',
                  trailing: StatusPill(
                    controller.history.value.recording
                        ? 'Recording'
                        : controller.history.value.available
                        ? 'Paused (service not running)'
                        : 'Not recording',
                    tone: controller.history.value.recording
                        ? Tone.success
                        : Tone.warning,
                  ),
                ),
                if (controller.history.value.available)
                  _Row(
                    'Stored',
                    value: [
                      if (controller.history.value.oldest != null)
                        'since ${Fmt.ago(controller.history.value.oldest)}',
                      Fmt.bytes(controller.history.value.sizeBytes),
                    ].join(' · '),
                  ),
                _Row(
                  'Keep traffic history',
                  trailing: _Dropdown<int>(
                    value: s.retentionDays.value,
                    items: {
                      7: '7 days',
                      30: '30 days',
                      90: '90 days',
                      180: '180 days',
                      365: '1 year',
                      s.retentionDays.value: '${s.retentionDays.value} days',
                    },
                    onChanged:
                        controller.historyBusy.value ||
                            !svc.service.value.running
                        ? null
                        : (v) => controller.setRetention(v),
                  ),
                ),
                if (controller.history.value.error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Notice(
                      'History write failed: ${controller.history.value.error}',
                      tone: Tone.danger,
                    ),
                  ),
                _Row(
                  'Log level',
                  trailing: _Dropdown<String>(
                    value: s.logLevel.value,
                    items: const {
                      'Error': 'Error',
                      'Info': 'Info',
                      'Debug': 'Debug',
                    },
                    onChanged: (v) => s.logLevel.value = v,
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed:
                        controller.historyBusy.value ||
                            !svc.service.value.running ||
                            !controller.history.value.available
                        ? null
                        : controller.clearHistory,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: context.colors.danger,
                    ),
                    icon: const Icon(Icons.delete_outline_rounded, size: 16),
                    label: const Text('Delete history…'),
                  ),
                ),
              ],
            ),
          ),
        ),
        Panel(
          title: 'Appearance',
          child: Obx(
            () => _Row(
              'Theme',
              trailing: SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ThemeMode.system, label: Text('System')),
                  ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                  ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                ],
                selected: {s.themeMode.value},
                onSelectionChanged: (v) => s.setThemeMode(v.first),
              ),
              last: true,
            ),
          ),
        ),
        Panel(
          title: 'Reset & recovery',
          subtitle: 'Removes only the rules this app created',
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Use this if a client cannot reach the internet and you suspect a stale rule. Also available from '
                  'the terminal: sudo hotspotctl restore',
                  style: context.text.bodySmall,
                ),
              ),
              const SizedBox(width: 16),
              Obx(
                () => OutlinedButton.icon(
                  onPressed: controller.restoring.value
                      ? null
                      : controller.restoreDefaults,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: context.colors.danger,
                  ),
                  icon: controller.restoring.value
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.restore_rounded, size: 16),
                  label: const Text('Restore defaults'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ServiceSection extends StatelessWidget {
  const _ServiceSection(
    this.c,
    this.s, {
    required this.busy,
    required this.launchAtLogin,
  });
  final SettingsController c;
  final ServiceStatusModel s;
  final bool busy;
  final bool launchAtLogin;

  @override
  Widget build(BuildContext context) {
    final tone = s.running
        ? Tone.success
        : s.state == ServiceState.enabled
        ? Tone.danger
        : Tone.warning;
    final (String text, Tone noticeTone) = switch (s.state) {
      _ when s.running => (
        'Policies are applied by a launchd daemon running as root. It re-applies them after restarts and '
            'when Internet Sharing is turned off and on, and follows IP changes. The app itself never runs as root.',
        Tone.accent,
      ),
      ServiceState.unavailable => (
        'The mock backend has no background service. Run without --dart-define=BACKEND=mock.',
        Tone.mock,
      ),
      ServiceState.requiresApproval => (
        'macOS is waiting for your approval: System Settings → General → Login Items & Extensions → '
            'allow "NetPilot" under "Allow in the Background".',
        Tone.warning,
      ),
      ServiceState.enabled when !s.teamSigned => (
        'Installed but not answering. This build is ad-hoc signed, and macOS refuses to launch the service '
            'from a rebuilt ad-hoc app ("Launch Constraint Violation"). Sign with your Apple Development team '
            '(macos/Runner/Configs/Signing.xcconfig), rebuild, then Reinstall.',
        Tone.danger,
      ),
      ServiceState.enabled => (
        'Installed but not answering: ${s.error ?? 'unknown error'}. If you rebuilt the app, use Reinstall. '
            'Diagnose: log show --last 10m --predicate \'eventMessage CONTAINS "hotspot-helper"\'',
        Tone.danger,
      ),
      _ when !s.embedded => (
        'This build does not contain the helper (Contents/MacOS/hotspot-helper). Rebuild the app.',
        Tone.danger,
      ),
      _ => (
        'Needed to enforce limits and blocks and to measure per-device traffic. macOS asks you to approve it in '
            'System Settings → General → Login Items & Extensions. The app itself never runs as root.',
        Tone.accent,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Row('Status', trailing: StatusPill(s.label, tone: tone)),
        if (s.running) ...[
          _Row('Version', value: s.version ?? '—'),
          _Row(
            'Process',
            value: [
              if (s.pid != null) 'pid ${s.pid}',
              if (s.startedAt != null) 'started ${Fmt.ago(s.startedAt)}',
            ].join(' · '),
          ),
          _Row('Managed devices', value: '${s.managedDevices}'),
        ],
        _Row(
          'Launch at login',
          trailing: Transform.scale(
            scale: 0.78,
            child: Switch(value: launchAtLogin, onChanged: null),
          ),
          last: true,
        ),
        const SizedBox(height: 10),
        Notice(text, tone: noticeTone),
        if (!s.teamSigned && s.state != ServiceState.unavailable) ...[
          const SizedBox(height: 8),
          const Notice(
            'This build is ad-hoc signed. The service may install once, but macOS refuses to launch it again '
            'after a rebuild. Set your team in macos/Runner/Configs/Signing.xcconfig.',
            tone: Tone.warning,
          ),
        ],
        if (s.lastError != null) ...[
          const SizedBox(height: 8),
          Notice('Last background error: ${s.lastError}', tone: Tone.danger),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (s.state == ServiceState.notRegistered ||
                s.state == ServiceState.notFound)
              FilledButton(
                onPressed: busy || !s.embedded ? null : c.installService,
                child: const Text('Install background service…'),
              ),
            if (s.state == ServiceState.requiresApproval)
              FilledButton(
                onPressed: busy ? null : c.openServiceSettings,
                child: const Text('Open Login Items settings'),
              ),
            if (s.state == ServiceState.enabled && !s.running)
              FilledButton(
                onPressed: busy ? null : c.reinstallService,
                child: const Text('Reinstall'),
              ),
            if (s.state == ServiceState.enabled ||
                s.state == ServiceState.requiresApproval)
              OutlinedButton(
                onPressed: busy ? null : c.uninstallService,
                style: OutlinedButton.styleFrom(
                  foregroundColor: context.colors.danger,
                ),
                child: const Text('Uninstall'),
              ),
            if (busy)
              const Padding(
                padding: EdgeInsets.all(8),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, {this.value, this.trailing, this.last = false});
  final String label;
  final String? value;
  final Widget? trailing;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 40),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(bottom: BorderSide(color: context.colors.border)),
      ),
      child: Row(
        children: [
          Expanded(child: Text(label, style: context.text.bodyMedium)),
          if (value != null)
            Text(
              value!,
              style: context.text.bodyMedium?.copyWith(
                color: context.colors.textMuted,
              ),
            ),
          ?trailing,
        ],
      ),
    );
  }
}

class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({
    required this.value,
    required this.items,
    required this.onChanged,
  });
  final T value;
  final Map<T, String> items;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButton<T>(
      value: value,
      isDense: true,
      underline: const SizedBox(),
      borderRadius: BorderRadius.circular(8),
      style: TextStyle(fontSize: 13, color: context.colors.text),
      items: [
        for (final e in items.entries)
          DropdownMenuItem(value: e.key, child: Text(e.value)),
      ],
      onChanged: onChanged == null
          ? null
          : (v) => v == null ? null : onChanged!(v),
    );
  }
}
