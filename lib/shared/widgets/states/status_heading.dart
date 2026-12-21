import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/core/theme/app_tokens.dart';

/// A single announcement for the current step in setup and recovery flows.
class StatusHeading extends StatelessWidget {
  const StatusHeading({super.key, required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      header: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: AppIconSize.xxl,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          AppSpacing.gapVerticalLg,
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
