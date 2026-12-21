import 'package:private_shelf/core/theme/app_tokens.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets.dart';

class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    required this.title,
    required this.children,
    this.cardWrapped = true,
    this.icon,
    this.badgeText,
    this.description,
  });

  final String title;
  final List<Widget> children;
  final bool cardWrapped;
  final IconData? icon;
  final String? badgeText;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final visibleChildren = children.where((child) {
      if (child == const SizedBox.shrink()) return false;
      if (child is SizedBox &&
          child.width == 0 &&
          child.height == 0 &&
          child.child == null) {
        return false;
      }
      return true;
    }).toList();

    if (visibleChildren.isEmpty) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    Widget contentWidget;
    if (cardWrapped) {
      // 子要素間にDividerを挟む
      final dividedChildren = <Widget>[];
      for (var i = 0; i < visibleChildren.length; i++) {
        dividedChildren.add(visibleChildren[i]);
        if (i < visibleChildren.length - 1) {
          dividedChildren.add(
            Divider(
              height: 1,
              thickness: 0.5,
              indent: 68,
              endIndent: AppSpacing.lg,
              color: colorScheme.outlineVariant.withValues(alpha: 0.3),
            ),
          );
        }
      }

      contentWidget = Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: Material(
          color: colorScheme.surface,
          borderRadius: AppRadius.radiusLg,
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: dividedChildren,
          ),
        ),
      );
    } else {
      contentWidget = Column(
        mainAxisSize: MainAxisSize.min,
        children: visibleChildren,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  children: [
                    Semantics(
                      header: true,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (icon != null) ...[
                            Icon(
                              icon,
                              size: AppIconSize.md,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                          ],
                          Flexible(
                            child: AppText(
                              title,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: colorScheme.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (badgeText != null)
                      AppText(
                        badgeText!,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                if (description != null) ...[
                  const SizedBox(height: 4),
                  AppText(
                    description!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      height: 1.3,
                    ),
                  ),
                ],
              ],
            ),
          ),
          contentWidget,
        ],
      ),
    );
  }
}
