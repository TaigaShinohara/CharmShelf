import 'package:material_ui/material_ui.dart';

/// Group fields and filter options without an extra card or duplicate icon.
class SheetSectionHeading extends StatelessWidget {
  const SheetSectionHeading({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      header: true,
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.onSurface,
        ),
      ),
    );
  }
}
