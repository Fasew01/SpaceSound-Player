import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/settings_providers.dart';

/// Onboarding genre picker shown on first launch.
class OnboardingScreen extends ConsumerStatefulWidget {
  /// Creates the screen.
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final Set<String> _selected = <String>{};

  static const List<String> _genres = <String>[
    'pop',
    'rock',
    'rap',
    'electronic',
    'phonk',
    'indie',
    'metal',
    'lofi',
    'classical',
    'rnb',
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    String labelFor(String key) => switch (key) {
      'pop' => l10n.genrePop,
      'rock' => l10n.genreRock,
      'rap' => l10n.genreRap,
      'electronic' => l10n.genreElectronic,
      'phonk' => l10n.genrePhonk,
      'indie' => l10n.genreIndie,
      'metal' => l10n.genreMetal,
      'lofi' => l10n.genreLofi,
      'classical' => l10n.genreClassical,
      'rnb' => l10n.genreRnb,
      _ => key,
    };

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 24),
              Text(
                l10n.onboardingTitle,
                style: theme.textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                l10n.onboardingSubtitle,
                style: theme.textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              Expanded(
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: _genres.map((genre) {
                    final selected = _selected.contains(genre);
                    return FilterChip(
                      label: Text(labelFor(genre)),
                      selected: selected,
                      onSelected: (value) {
                        setState(() {
                          if (value) {
                            _selected.add(genre);
                          } else {
                            _selected.remove(genre);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _finish,
                child: Text(l10n.onboardingStart),
              ),
              const SizedBox(height: 8),
              TextButton(onPressed: _skip, child: Text(l10n.onboardingSkip)),
            ],
          ),
        ),
      ),
    );
  }

  void _finish() {
    final notifier = ref.read(settingsProvider.notifier);
    notifier.setFavoriteGenres(_selected.toList());
    notifier.setOnboardingDone(true);
    context.go('/');
  }

  void _skip() {
    final notifier = ref.read(settingsProvider.notifier);
    notifier.setOnboardingDone(true);
    context.go('/');
  }
}
