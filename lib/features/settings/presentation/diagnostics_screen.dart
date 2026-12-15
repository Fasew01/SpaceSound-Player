import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/network/proxy_config.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/settings/diagnostics/diagnostics_controller.dart';

/// Live diagnostics screen (spec 8.9): sources, mirrors and proxy.
class DiagnosticsScreen extends ConsumerWidget {
  /// Creates the screen.
  const DiagnosticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final checks = ref.watch(diagnosticsProvider);
    final version = ref.watch(appVersionProvider).value ?? '...';
    final logs = ref.watch(logInfoProvider).value;
    final priority = ref.watch(settingsProvider).sourcePriority;
    final order = recommendationSourceOrder(priority)
        .map(_sourceLabel)
        .join(' → ');

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsDiagnostics)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () =>
                    ref.read(diagnosticsProvider.notifier).runAll(),
                icon: const Icon(Icons.play_arrow),
                label: Text(l10n.diagRunAll),
              ),
              OutlinedButton.icon(
                onPressed: () => _copyReport(context, ref),
                icon: const Icon(Icons.copy_all_outlined),
                label: Text(l10n.diagCopyReport),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: Text(l10n.diagAppInfo),
                  subtitle: Text('$version · ${Platform.operatingSystem}'),
                ),
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(l10n.diagLogs),
                  subtitle: Text(
                    logs == null ? '...' : '${logs.path}\n${_size(logs.bytes)}',
                  ),
                  isThreeLine: true,
                ),
                ListTile(
                  leading: const Icon(Icons.queue_music),
                  title: Text(l10n.diagRecommendationSources),
                  subtitle: Text(order),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          for (final check in DiagCheck.values)
            _CheckTile(
              check: check,
              snapshot: checks[check] ?? CheckSnapshot.idle,
            ),
          const SizedBox(height: 8),
          const _ProxyCard(),
        ],
      ),
    );
  }

  static String _size(int bytes) => '${(bytes / 1024).toStringAsFixed(1)} KB';

  static String _sourceLabel(RecommendationSourceKind kind) => switch (kind) {
    RecommendationSourceKind.youtubeMusic => 'YouTube Music (InnerTube)',
    RecommendationSourceKind.soundcloud => 'SoundCloud',
  };

  Future<void> _copyReport(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final checks = ref.read(diagnosticsProvider);
    final logs = ref.read(logInfoProvider).value;
    final priority = ref.read(settingsProvider).sourcePriority;
    final order = recommendationSourceOrder(priority)
        .map(_sourceLabel)
        .join(' -> ');
    final report = StringBuffer('SpaceSound diagnostics\n')
      ..writeln('proxy: ${ref.read(proxyProvider).label}')
      ..writeln('recommendation sources: $order')
      ..writeln('logs: ${logs?.path ?? '?'}')
      ..writeln('log size: ${logs == null ? '?' : _size(logs.bytes)}');
    for (final check in DiagCheck.values) {
      final snapshot = checks[check];
      report.writeln(
        '${check.name}: ${snapshot?.status.name ?? 'idle'} '
        '${snapshot?.elapsed?.inMilliseconds ?? '-'} ms '
        '${snapshot?.message ?? ''}',
      );
    }
    await Clipboard.setData(ClipboardData(text: report.toString()));
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.diagReportCopied)));
    }
  }
}

class _CheckTile extends ConsumerWidget {
  const _CheckTile({required this.check, required this.snapshot});

  final DiagCheck check;
  final CheckSnapshot snapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final (icon, color) = switch (snapshot.status) {
      CheckStatus.idle => (Icons.radio_button_unchecked, null),
      CheckStatus.running => (Icons.hourglass_top, null),
      CheckStatus.ok => (Icons.check_circle, Colors.green),
      CheckStatus.warn => (Icons.warning_amber_rounded, Colors.orange),
      CheckStatus.fail => (Icons.error, Colors.red),
    };
    final elapsed = snapshot.elapsed;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(_title(l10n, check)),
      subtitle: Text(
        [
          if (snapshot.message.isNotEmpty) snapshot.message,
          if (elapsed != null) '${elapsed.inMilliseconds} ms',
        ].join(' · '),
      ),
      trailing: const Icon(Icons.refresh),
      onTap: () => ref.read(diagnosticsProvider.notifier).run(check),
    );
  }

  String _title(AppLocalizations l10n, DiagCheck check) => switch (check) {
    DiagCheck.soundCloud => l10n.diagSoundCloud,
    DiagCheck.soundCloudAudio => l10n.diagSoundCloudAudio,
    DiagCheck.audius => 'Audius',
    DiagCheck.youtubeMusic => l10n.diagYoutubeMusic,
    DiagCheck.youtubeMirrors => 'YouTube-зеркала',
    DiagCheck.lrcLib => l10n.diagLrcLib,
    DiagCheck.genius => l10n.diagGenius,
    DiagCheck.proxy => l10n.diagProxy,
  };
}

class _ProxyCard extends ConsumerStatefulWidget {
  const _ProxyCard();

  @override
  ConsumerState<_ProxyCard> createState() => _ProxyCardState();
}

class _ProxyCardState extends ConsumerState<_ProxyCard> {
  late final TextEditingController _host;
  late final TextEditingController _port;
  late ProxyKind _kind;

  @override
  void initState() {
    super.initState();
    final config = ref.read(proxyProvider);
    _host = TextEditingController(text: config.host);
    _port = TextEditingController(
      text: config.isEnabled ? '${config.port}' : '',
    );
    _kind = config.kind;
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  void _apply() {
    ref
        .read(settingsProvider.notifier)
        .setProxy(
          ProxyConfig(
            kind: _kind,
            host: _host.text.trim(),
            port: int.tryParse(_port.text.trim()) ?? 0,
          ),
        );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final current = ref.watch(proxyProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.diagProxy,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(l10n.diagProxyCurrent(current.label)),
            const SizedBox(height: 12),
            SegmentedButton<ProxyKind>(
              segments: [
                ButtonSegment(
                  value: ProxyKind.http,
                  label: Text(l10n.diagProxyHttp),
                ),
                ButtonSegment(
                  value: ProxyKind.socks5,
                  label: Text(l10n.diagProxySocks5),
                ),
              ],
              selected: {_kind},
              onSelectionChanged: (value) =>
                  setState(() => _kind = value.first),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _host,
                    decoration: InputDecoration(hintText: l10n.diagProxyHost),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _port,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(hintText: l10n.diagProxyPort),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: _apply,
                  child: Text(l10n.diagProxyApply),
                ),
              ],
            ),
            const SizedBox(height: 4),
            TextButton.icon(
              onPressed: () {
                _host.clear();
                _port.clear();
                ref.read(settingsProvider.notifier).setProxy(ProxyConfig.none);
              },
              icon: const Icon(Icons.link_off),
              label: Text(l10n.diagProxyOff),
            ),
          ],
        ),
      ),
    );
  }
}
