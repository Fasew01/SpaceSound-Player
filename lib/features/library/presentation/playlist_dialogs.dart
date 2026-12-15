import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';

/// Shows a dialog that asks for a playlist name.
///
/// Returns the trimmed name, or `null` when the dialog was cancelled.
Future<String?> promptPlaylistName(BuildContext context) async {
  final controller = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (dialogContext) {
      final l10n = AppLocalizations.of(dialogContext);
      return AlertDialog(
        title: Text(l10n.plNewTitle),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(hintText: l10n.plNameHint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: Text(l10n.plCreateAction),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(null),
            child: Text(l10n.plCancel),
          ),
        ],
      );
    },
  );
  return result;
}
