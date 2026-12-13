import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/shared/widgets/empty_state.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Search tab. The query field works, results arrive in step 6.
class SearchScreen extends StatelessWidget {
  /// Creates the search tab.
  const SearchScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ScreenBody(
      title: l10n.navSearch,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            decoration: InputDecoration(
              hintText: l10n.searchHint,
              prefixIcon: const Icon(Icons.search),
            ),
            textInputAction: TextInputAction.search,
          ),
          Expanded(
            child: EmptyState(
              icon: Icons.travel_explore,
              title: l10n.searchEmptyTitle,
              body: l10n.searchEmptyBody,
            ),
          ),
        ],
      ),
    );
  }
}
