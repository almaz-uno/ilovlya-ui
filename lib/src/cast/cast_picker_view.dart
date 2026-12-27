import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../keyboard_shortcuts.dart';
import '../localization/app_localizations.dart';
import '../tv/tv_api.dart';
import '../tv/tv_models.dart';
import '../tv/tv_pairing_view.dart';
import 'cast_models.dart';
import 'cast_providers.dart';

/// User selection returned from [CastPickerView.show].
sealed class CastPickerChoice {
  const CastPickerChoice();
}

class CastPickerChromecast extends CastPickerChoice {
  const CastPickerChromecast(this.device);
  final ChromecastDevice device;
}

class CastPickerBrowserTv extends CastPickerChoice {
  const CastPickerBrowserTv(this.session);
  final TvSession session;
}

class CastPickerDisconnectChromecast extends CastPickerChoice {
  const CastPickerDisconnectChromecast();
}

/// Unified modal receiver picker combining LAN/manual Chromecasts and paired Browser TVs (`/tv`).
class CastPickerView extends ConsumerWidget {
  const CastPickerView({
    super.key,
    required this.recordingId,
  });

  final String recordingId;

  /// Opens the unified picker as a modal bottom sheet (or centered dialog on wide screens).
  static Future<CastPickerChoice?> show(BuildContext context, {required String recordingId}) {
    final isWide = MediaQuery.sizeOf(context).width >= 600;
    if (isWide) {
      return showDialog<CastPickerChoice>(
        context: context,
        builder: (context) => DialogShortcuts(
          child: Dialog(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460, maxHeight: 560),
              child: CastPickerView(recordingId: recordingId),
            ),
          ),
        ),
      );
    }
    return showModalBottomSheet<CastPickerChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        builder: (context, scrollController) => CastPickerView(recordingId: recordingId),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final ccSession = ref.watch(chromecastSessionProvider);
    final devicesView = ref.watch(chromecastDevicesProvider);
    final tvSessionsAsync = ref.watch(tvSessionsProvider);

    final liveTvSessions = (tvSessionsAsync.value ?? const <TvSession>[]).where((s) => s.isLive).toList();

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
            child: Row(
              children: [
                const Icon(Icons.cast),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(l10n.castPickerTitle, style: theme.textTheme.titleLarge),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                if (ccSession.isConnected && ccSession.device != null) ...[
                  _ActiveChromecastBanner(
                    device: ccSession.device!,
                    controlsCurrentRecording: ccSession.controlsRecording(recordingId),
                    onCastHere: () => Navigator.of(context).pop(CastPickerChromecast(ccSession.device!)),
                    onDisconnect: () => Navigator.of(context).pop(const CastPickerDisconnectChromecast()),
                  ),
                  const Divider(height: 16),
                ],
                _SectionHeader(
                  title: l10n.castSectionChromecast,
                  trailing: devicesView.isScanning
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                ),
                if (devicesView.discoveryError != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    child: Material(
                      color: theme.colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            Icon(Icons.info_outline, size: 18, color: theme.colorScheme.onSecondaryContainer),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                l10n.castDiscoveryUnavailable,
                                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSecondaryContainer),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (devicesView.devices.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    child: Text(
                      devicesView.isScanning ? l10n.castScanning : l10n.castNoChromecastFound,
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  )
                else
                  for (final device in devicesView.devices)
                    ListTile(
                      key: ValueKey('cast_device_${device.endpointKey}'),
                      leading: Icon(device.isVideoCapable ? Icons.cast : Icons.speaker),
                      title: Text(device.name),
                      subtitle: Text(
                        device.model.isNotEmpty
                            ? '${device.model} • ${formatEndpointLabel(device.host, device.port)}'
                            : formatEndpointLabel(device.host, device.port),
                      ),
                      trailing: device.isManual
                          ? IconButton(
                              key: ValueKey('cast_delete_manual_${device.endpointKey}'),
                              icon: const Icon(Icons.delete_outline),
                              tooltip: l10n.castRemoveManualDevice,
                              onPressed: () {
                                ref.read(manualChromecastDevicesProvider.notifier).removeEndpoint(device.host, device.port);
                              },
                            )
                          : null,
                      onTap: () => Navigator.of(context).pop(CastPickerChromecast(device)),
                    ),
                if (liveTvSessions.isNotEmpty) ...[
                  const Divider(height: 16),
                  _SectionHeader(title: l10n.castSectionBrowserTv),
                  for (final session in liveTvSessions)
                    ListTile(
                      key: ValueKey('cast_browser_tv_${session.id}'),
                      leading: const Icon(Icons.tv),
                      title: Text(
                        liveTvSessions.length > 1
                            ? l10n.castBrowserTvLabelWithId(session.id.length > 6 ? session.id.substring(0, 6) : session.id)
                            : l10n.castBrowserTvLabel,
                      ),
                      subtitle: Text(_tvPhaseLabel(l10n, session.phase)),
                      onTap: () => Navigator.of(context).pop(CastPickerBrowserTv(session)),
                    ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('cast_add_by_ip_button'),
                  icon: const Icon(Icons.add_link),
                  label: Text(l10n.castAddByIp),
                  onPressed: () => _addManualChromecast(context, ref),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('cast_pair_browser_tv_button'),
                  icon: const Icon(Icons.qr_code),
                  label: Text(l10n.castPairBrowserTv),
                  onPressed: () => _pairBrowserTv(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _tvPhaseLabel(AppLocalizations l10n, String phase) {
    return switch (phase) {
      TvPhase.playing => l10n.tvStatusPlaying,
      TvPhase.paused => l10n.tvStatusPaused,
      TvPhase.loading => l10n.tvStatusLoading,
      _ => l10n.tvStatusReady,
    };
  }

  Future<void> _addManualChromecast(BuildContext context, WidgetRef ref) async {
    final endpoint = await _ManualChromecastDialog.show(context);
    if (endpoint == null || !context.mounted) {
      return;
    }
    await ref.read(manualChromecastDevicesProvider.notifier).addEndpoint(
          host: endpoint.host,
          port: endpoint.port,
          name: endpoint.name,
        );
    if (!context.mounted) {
      return;
    }
    Navigator.of(context).pop(CastPickerChromecast(endpoint.toDevice()));
  }

  Future<void> _pairBrowserTv(BuildContext context) async {
    final session = await TvPairingView.show(context);
    if (session != null && context.mounted) {
      Navigator.of(context).pop(CastPickerBrowserTv(session));
    }
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    this.trailing,
  });

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Row(
        children: [
          Expanded(child: Text(title, style: style)),
          ?trailing,
        ],
      ),
    );
  }
}

class _ActiveChromecastBanner extends StatelessWidget {
  const _ActiveChromecastBanner({
    required this.device,
    required this.controlsCurrentRecording,
    required this.onCastHere,
    required this.onDisconnect,
  });

  final ChromecastDevice device;
  final bool controlsCurrentRecording;
  final VoidCallback onCastHere;
  final VoidCallback onDisconnect;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Material(
        key: const ValueKey('cast_active_device_banner'),
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.cast_connected, color: theme.colorScheme.onPrimaryContainer),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.castActiveDeviceBanner(device.name),
                      style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.onPrimaryContainer),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (!controlsCurrentRecording)
                    FilledButton.tonal(
                      key: const ValueKey('cast_here_button'),
                      onPressed: onCastHere,
                      child: Text(l10n.castHere),
                    ),
                  TextButton(
                    key: const ValueKey('cast_disconnect_banner_button'),
                    onPressed: onDisconnect,
                    child: Text(l10n.tvDisconnect),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ManualChromecastDialog extends StatefulWidget {
  const _ManualChromecastDialog();

  static Future<ManualChromecastEndpoint?> show(BuildContext context) {
    return showDialog<ManualChromecastEndpoint>(
      context: context,
      builder: (_) => const DialogShortcuts(child: _ManualChromecastDialog()),
    );
  }

  @override
  State<_ManualChromecastDialog> createState() => _ManualChromecastDialogState();
}

class _ManualChromecastDialogState extends State<_ManualChromecastDialog> {
  final _hostController = TextEditingController();
  final _portController = TextEditingController(text: '$defaultChromecastPort');
  final _nameController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _submit() {
    final l10n = AppLocalizations.of(context)!;
    final rawHost = _hostController.text.trim();
    final rawPort = _portController.text.trim();

    if (rawPort.isNotEmpty) {
      final parsedPort = int.tryParse(rawPort);
      if (parsedPort == null || parsedPort < 1 || parsedPort > 65535) {
        setState(() => _errorText = l10n.castManualInvalidPort);
        return;
      }
    }

    final parsed = parseHostPort(rawHost, rawPort: rawPort.isEmpty ? null : rawPort);
    if (parsed == null) {
      setState(() => _errorText = l10n.castManualInvalidHost);
      return;
    }

    final (host, port) = parsed;
    Navigator.of(context).pop(
      ManualChromecastEndpoint(
        host: host,
        port: port,
        name: _nameController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(l10n.castManualDialogTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('cast_manual_host_field'),
            controller: _hostController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: l10n.castManualHostLabel,
              hintText: l10n.castManualHostHint,
              errorText: _errorText,
            ),
            textInputAction: TextInputAction.next,
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('cast_manual_port_field'),
            controller: _portController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: l10n.castManualPortLabel),
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('cast_manual_name_field'),
            controller: _nameController,
            decoration: InputDecoration(labelText: l10n.castManualNameLabel),
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('cast_manual_submit_button'),
          onPressed: _submit,
          child: Text(l10n.tvPairConnect),
        ),
      ],
    );
  }
}
