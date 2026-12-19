import 'package:private_shelf/core/theme/app_tokens.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

/// `MarkdownStyleSheet.fromTheme` と同じ既定スタイルを、material_uiの
/// [ThemeData] から作る。
///
/// flutter_markdown_plusの `fromTheme` は旧flutter/materialの `ThemeData`
/// しか受け取れない。material_uiへ対応した版が出たら、この関数は削除して
/// `fromTheme` に戻す。
MarkdownStyleSheet markdownStyleSheetFromTheme(ThemeData theme) {
  final textTheme = theme.textTheme;
  final colorScheme = theme.colorScheme;
  final bodyMedium = textTheme.bodyMedium!;

  return MarkdownStyleSheet(
    a: const TextStyle(color: Colors.blue),
    p: bodyMedium,
    pPadding: EdgeInsets.zero,
    code: bodyMedium.copyWith(
      backgroundColor: theme.cardTheme.color,
      fontFamily: 'monospace',
      fontSize: bodyMedium.fontSize! * 0.85,
    ),
    h1: textTheme.headlineSmall,
    h1Padding: EdgeInsets.zero,
    h2: textTheme.titleLarge,
    h2Padding: EdgeInsets.zero,
    h3: textTheme.titleMedium,
    h3Padding: EdgeInsets.zero,
    h4: textTheme.bodyLarge,
    h4Padding: EdgeInsets.zero,
    h5: textTheme.bodyLarge,
    h5Padding: EdgeInsets.zero,
    h6: textTheme.bodyLarge,
    h6Padding: EdgeInsets.zero,
    em: const TextStyle(fontStyle: FontStyle.italic),
    strong: const TextStyle(fontWeight: FontWeight.bold),
    del: const TextStyle(decoration: TextDecoration.lineThrough),
    blockquote: bodyMedium,
    img: bodyMedium,
    checkbox: bodyMedium.copyWith(color: theme.primaryColor),
    blockSpacing: 8,
    listIndent: 24,
    listBullet: bodyMedium,
    listBulletPadding: const EdgeInsets.only(right: 4),
    tableHead: const TextStyle(fontWeight: FontWeight.w600),
    tableBody: bodyMedium,
    tableHeadAlign: TextAlign.center,
    tablePadding: const EdgeInsets.only(bottom: 4),
    tableBorder: TableBorder.all(color: theme.dividerColor),
    tableColumnWidth: const FlexColumnWidth(),
    tableCellsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    tableCellsDecoration: const BoxDecoration(),
    blockquotePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    blockquoteDecoration: BoxDecoration(
      color: colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(AppRadius.xs),
      border: Border(left: BorderSide(color: colorScheme.primary, width: 3)),
    ),
    codeblockPadding: const EdgeInsets.all(8),
    codeblockDecoration: BoxDecoration(
      color: theme.cardTheme.color ?? theme.cardColor,
      borderRadius: BorderRadius.circular(AppRadius.xs),
    ),
    horizontalRuleDecoration: BoxDecoration(
      border: Border(top: BorderSide(width: 5, color: theme.dividerColor)),
    ),
  );
}
