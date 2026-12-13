import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/shared/widgets/empty_state.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Start tab: recommendations and the play queue (step 7).
class MySpaceScreen extends StatelessWidget {
  /// Creates the My Space tab.
  const MySpaceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ScreenBody(
      title: l10n.navMySpace,
      child: EmptyState(
        icon: Icons.rocket_launch_outlined,
        title: l10n.mySpaceEmptyTitle,
        body: l10n.mySpaceEmptyBody,
      ),
    );
  }
}
