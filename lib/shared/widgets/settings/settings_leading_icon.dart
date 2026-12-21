import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/core/theme/app_tokens.dart';

/// Keep ordinary settings neutral. Reserve a backing for explicit status colors.
class SettingsLeadingIcon extends StatelessWidget {
  const SettingsLeadingIcon(
    this.icon, {
    super.key,
    this.color,
    this.background,
  });

  final IconData icon;
  final Color? color;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: background == null
          ? null
          : BoxDecoration(color: background, borderRadius: AppRadius.radiusMd),
      child: Icon(
        icon,
        size: AppIconSize.lg,
        color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}
