import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/network/proxy_config.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/settings/diagnostics/diagnostics_controller.dart';
import 'package:spacesound/features/sources/adaptive_source_scorer.dart';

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
      // The list scrolls across the full window; only the content column is
      // constrained, so wheel and touch scrolling work anywhere on screen.
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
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
                      OutlinedButton.icon(
                        onPressed: () => _copyLogPath(context, ref),
                        icon: const Icon(Icons.folder_copy_outlined),
                        label: Text(l10n.diagCopyLogPath),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _shareLog(context, ref),
                        icon: const Icon(Icons.share_outlined),
                        label: Text(l10n.diagShareLog),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _diagCard(
                    context,
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.info_outline),
                          title: Text(l10n.diagAppInfo),
                          subtitle: Text(
                            '$version · ${Platform.operatingSystem}',
                          ),
                        ),
                        ListTile(
                          leading: const Icon(Icons.folder_outlined),
                          title: Text(l10n.diagLogs),
                          subtitle: Text(
                            logs == null
                                ? '...'
                                : '${logs.path}\n${_size(logs.bytes)}',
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
                  const _AdaptiveSourcesCard(),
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
            ),
          ),
        ],
      ),
    );
  }

  static String _size(int bytes) => '${(bytes / 1024).toStringAsFixed(1)} KB';

  static String _sourceLabel(RecommendationSourceKind kind) => switch (kind) {
    RecommendationSourceKind.youtubeMusic => 'YouTube Music (InnerTube)',
    RecommendationSourceKind.piped => 'Piped (relatedStreams)',
    RecommendationSourceKind.deezer => 'Deezer (artist graph)',
    RecommendationSourceKind.rusmp3 => 'RusMp3 (open RF catalogue)',
    RecommendationSourceKind.soundcloud => 'SoundCloud',
  };

  Future<void> _copyLogPath(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final logs = await ref.read(logInfoProvider.future);
    await Clipboard.setData(ClipboardData(text: logs.path));
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.diagLogPathCopied)));
    }
  }

  /// Copies the whole current log to the clipboard: one tap on a phone, then
  /// paste it into any chat or mail to send the log.
  Future<void> _shareLog(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    try {
      final logs = await ref.read(logInfoProvider.future);
      final file = File(logs.path);
      final text = await file.exists() ? await file.readAsString() : logs.path;
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.diagLogCopied)));
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.diagLogShareFailed)));
      }
    }
  }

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

/// Unified diagnostics card: flat surface with a thin outline border.
Widget _diagCard(BuildContext context, {required Widget child}) {
  final colors = Theme.of(context).colorScheme;
  return Card(
    elevation: 0,
    margin: const EdgeInsets.only(bottom: 8),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.3)),
    ),
    child: child,
  );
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
    return _diagCard(
      context,
      child: ListTile(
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
      ),
    );
  }

  String _title(AppLocalizations l10n, DiagCheck check) => switch (check) {
    DiagCheck.soundCloud => l10n.diagSoundCloud,
    DiagCheck.soundCloudAudio => l10n.diagSoundCloudAudio,
    DiagCheck.audius => 'Audius',
    DiagCheck.rusMp3 => l10n.diagRusMp3,
    DiagCheck.youtubeMusic => l10n.diagYoutubeMusic,
    DiagCheck.youtubeMirrors => 'YouTube-зеркала',
    DiagCheck.lrcLib => l10n.diagLrcLib,
    DiagCheck.genius => l10n.diagGenius,
    DiagCheck.proxy => l10n.diagProxy,
  };
}

/// Shows live availability and ping of every source from the adaptive scorer.
class _AdaptiveSourcesCard extends ConsumerWidget {
  const _AdaptiveSourcesCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scorer = ref.watch(adaptiveSourceScorerProvider);
    final checked = scorer.lastChecked;
    return _diagCard(
      context,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.diagAdaptiveSources,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: l10n.diagRunAll,
                  icon: scorer.refreshing
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                  onPressed: scorer.refreshing
                      ? null
                      : () => ref
                            .read(adaptiveSourceScorerProvider.notifier)
                            .refresh(),
                ),
              ],
            ),
            if (checked != null)
              Text(
                checked.toLocal().toString().substring(0, 19),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 8),
            for (final kind in AdaptiveSourceKind.values)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  switch (scorer.statusOf(kind)) {
                    null => Icons.radio_button_unchecked,
                    final status when status.available => Icons.check_circle,
                    _ => Icons.error,
                  },
                  color: switch (scorer.statusOf(kind)) {
                    null => null,
                    final status when status.available => Colors.green,
                    _ => Colors.red,
                  },
                ),
                title: Text(_label(kind)),
                subtitle: Text(switch (scorer.statusOf(kind)) {
                  null => '...',
                  final status when status.available =>
                    status.latencyMs == null ? '—' : '${status.latencyMs} ms',
                  final status => status.error ?? 'unavailable',
                }),
              ),
          ],
        ),
      ),
    );
  }

  static String _label(AdaptiveSourceKind kind) => switch (kind) {
    AdaptiveSourceKind.youtubeMusic => 'YouTube Music (InnerTube)',
    AdaptiveSourceKind.youtube => 'YouTube (audio stream)',
    AdaptiveSourceKind.piped => 'Piped (recommendations)',
    AdaptiveSourceKind.deezer => 'Deezer (recommendations)',
    AdaptiveSourceKind.soundcloud => 'SoundCloud',
    AdaptiveSourceKind.rusmp3 => 'RusMp3',
    AdaptiveSourceKind.audius => 'Audius',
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
    return _diagCard(
      context,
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
                  flex: 3,
                  child: TextField(
                    controller: _host,
                    decoration: InputDecoration(hintText: l10n.diagProxyHost),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 88,
                  child: TextField(
                    key: const ValueKey('diag_proxy_port'),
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
