import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/cache/cover_cache.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Settings tab. Only the real controls are shown; the rest arrives later.
class SettingsScreen extends ConsumerWidget {
  /// Creates the settings tab.
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    return ScreenBody(
      title: l10n.navSettings,
      child: ListView(
        children: [
          Text(
            l10n.settingsAppearance,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.contrast),
            title: Text(l10n.settingsOled),
            subtitle: Text(l10n.settingsOledSubtitle),
            value: settings.oled,
            onChanged: notifier.setOled,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.translate),
            title: Text(l10n.settingsLanguage),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SegmentedButton<AppLanguage>(
                segments: [
                  ButtonSegment(
                    value: AppLanguage.system,
                    label: Text(l10n.languageSystem),
                  ),
                  ButtonSegment(
                    value: AppLanguage.ru,
                    label: Text(l10n.languageRu),
                  ),
                  ButtonSegment(
                    value: AppLanguage.en,
                    label: Text(l10n.languageEn),
                  ),
                ],
                selected: {settings.language},
                onSelectionChanged: (value) =>
                    notifier.setLanguage(value.first),
              ),
            ),
          ),
          const Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.hub_outlined),
            title: Text(l10n.settingsSource),
            subtitle: Text(l10n.settingsSourceSoon),
            trailing: Text(l10n.settingsSourceAuto),
          ),
          const Divider(),
          Text(
            l10n.settingsCovers,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(l10n.settingsCoverCache),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(
                    value: 50,
                    label: Text(
                      '50',
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: 100,
                    label: Text(
                      '100',
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: 200,
                    label: Text(
                      '200',
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: 500,
                    label: Text(
                      '500',
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                selected: {settings.coverCacheLimitMb},
                onSelectionChanged: (value) =>
                    notifier.setCoverCacheLimit(value.first),
              ),
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.delete_sweep_outlined),
            title: Text(l10n.settingsClearCoverCache),
            onTap: () async {
              await CoverCache.cleanup(0);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(l10n.settingsCoverCacheCleared)),
                );
              }
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.import_export),
            title: Text(l10n.backupTitle),
            onTap: () => context.push('/backup'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.interests_outlined),
            title: Text(l10n.settingsFavoriteGenres),
            onTap: () {
              ref.read(settingsProvider.notifier).setOnboardingDone(false);
              ref.read(settingsProvider.notifier).setFavoriteGenres(const []);
              context.push('/onboarding');
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.monitor_heart_outlined),
            title: Text(l10n.settingsDiagnostics),
            subtitle: Text(l10n.settingsDiagnosticsSoon),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/settings/diagnostics'),
          ),
        ],
      ),
    );
  }
}
