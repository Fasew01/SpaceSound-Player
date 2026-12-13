import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/shared/widgets/empty_state.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Library tab: likes and history (step 5).
class LibraryScreen extends StatelessWidget {
  /// Creates the library tab.
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ScreenBody(
      title: l10n.navLibrary,
      child: EmptyState(
        icon: Icons.library_music_outlined,
        title: l10n.libraryEmptyTitle,
        body: l10n.libraryEmptyBody,
      ),
    );
  }
}
