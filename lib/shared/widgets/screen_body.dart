import 'package:material_ui/material_ui.dart';

/// Common page frame: safe area, title and body, with page padding.
class ScreenBody extends StatelessWidget {
  /// Wraps [child] under a [title].
  const ScreenBody({
    super.key,
    required this.title,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 0),
  });

  /// Page title shown at the top.
  final String title;

  /// Page content below the title.
  final Widget child;

  /// Outer padding of the page.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 12),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}
