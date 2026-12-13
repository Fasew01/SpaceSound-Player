import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/theme_providers.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Settings tab. Only the real controls are shown; the rest arrives later.
class SettingsScreen extends ConsumerWidget {
  /// Creates the settings tab.
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final oled = ref.watch(oledModeProvider);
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
            value: oled,
            onChanged: ref.read(oledModeProvider.notifier).set,
          ),
          const Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.hub_outlined),
            title: Text(l10n.settingsSource),
            subtitle: Text(l10n.settingsSourceSoon),
            trailing: Text(l10n.settingsSourceAuto),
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
