import 'package:material_ui/material_ui.dart';

/// Centered placeholder for empty, not-yet-built screens (section 8.4).
class EmptyState extends StatelessWidget {
  /// Creates an empty state with an [icon], a [title] and an optional [body].
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.body,
  });

  /// Large icon shown above the title.
  final IconData icon;

  /// Short headline.
  final String title;

  /// Optional explanation under the title.
  final String? body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text(
              title,
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            if (body != null) ...[
              const SizedBox(height: 8),
              Text(
                body!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
