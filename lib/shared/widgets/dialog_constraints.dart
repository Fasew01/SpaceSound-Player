import 'package:material_ui/material_ui.dart';

/// Desktop dialog width range: 420–560 px on wide windows, unchanged on
/// phones where a fixed minimum would overflow.
BoxConstraints? desktopDialogConstraints(BuildContext context) {
  if (MediaQuery.sizeOf(context).width < 768) return null;
  return const BoxConstraints(minWidth: 420, maxWidth: 560);
}
