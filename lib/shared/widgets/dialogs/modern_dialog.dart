import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_tokens.dart';
import '../text/app_text.dart';

/// 内容と操作を一つの面にまとめたダイアログ。
class ModernDialog extends StatelessWidget {
  const ModernDialog({
    super.key,
    this.title,
    required this.child,
    this.actions,
    this.maxWidth = 600,
    this.contentPadding = const EdgeInsets.fromLTRB(24, 20, 24, 8),
    this.showBlur = false,
  });

  final String? title;
  final Widget child;
  final List<Widget>? actions;
  final double maxWidth;
  final EdgeInsets contentPadding;
  final bool showBlur;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final Widget dialogContent = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                child: Semantics(
                  header: true,
                  child: AppText(
                    title!,
                    style:
                        theme.dialogTheme.titleTextStyle ??
                        theme.textTheme.titleLarge,
                  ),
                ),
              ),
            Flexible(
              child: SingleChildScrollView(
                padding: contentPadding,
                child: child,
              ),
            ),
            if (actions != null && actions!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: AppSpacing.sm,
                  overflowSpacing: AppSpacing.sm,
                  overflowAlignment: OverflowBarAlignment.end,
                  children: actions!,
                ),
              ),
          ],
        ),
      ),
    );

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.xl,
      ),
      child: ClipRRect(
        borderRadius: AppRadius.radiusXl,
        child: showBlur
            ? BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: ColoredBox(
                  color: theme.colorScheme.surface.withValues(alpha: 0.9),
                  child: dialogContent,
                ),
              )
            : ColoredBox(
                color: theme.colorScheme.surface,
                child: dialogContent,
              ),
      ),
    );
  }
}

/// モダンなダイアログを表示する便利な関数
Future<T?> showModernDialog<T>(
  BuildContext context, {
  String? title,
  required Widget child,
  List<Widget>? actions,
  double maxWidth = 600,
  bool barrierDismissible = true,
  bool useRootNavigator = false,
  bool showBlur = false,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: 0.5),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200),
    useRootNavigator: useRootNavigator,
    pageBuilder: (context, animation, secondaryAnimation) {
      return ModernDialog(
        title: title,
        actions: actions,
        maxWidth: maxWidth,
        showBlur: showBlur,
        child: child,
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curve = animation.status == AnimationStatus.reverse
          ? Curves.easeInCubic
          : Curves.easeOutCubic;

      return FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: curve),
        child: ScaleTransition(
          scale: Tween<double>(
            begin: 0.92,
            end: 1.0,
          ).animate(CurvedAnimation(parent: animation, curve: curve)),
          child: child,
        ),
      );
    },
  );
}
