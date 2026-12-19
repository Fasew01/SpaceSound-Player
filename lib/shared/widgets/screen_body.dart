import 'package:material_ui/material_ui.dart';

/// Common page frame: safe area, title and body, with page padding.
class ScreenBody extends StatelessWidget {
  /// Wraps [child] under a [title].
  const ScreenBody({
    super.key,
    required this.title,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 0),
    this.showBackButton,
  });

  /// Page title shown at the top.
  final String title;

  /// Whether to show the back button. When null, follows [Navigator.canPop].
  final bool? showBackButton;

  /// Page content below the title.
  final Widget child;

  /// Outer padding of the page.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final wide = width > 800;
    final desktop = width > 1200;
    final canPop = Navigator.canPop(context);
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1840),
          child: Padding(
            padding: wide
                ? EdgeInsets.fromLTRB(
                    desktop ? 28 : 16,
                    12,
                    desktop ? 28 : 16,
                    0,
                  )
                : padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if ((showBackButton ?? canPop))
                      IconButton(
                        icon: const Icon(Icons.arrow_back),
                        onPressed: () => Navigator.pop(context),
                      ),
                    Expanded(
                      child: Text(
                        title,
                        style: desktop
                            ? theme.textTheme.headlineMedium
                            : theme.textTheme.headlineSmall,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: wide ? 12 : 8),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
