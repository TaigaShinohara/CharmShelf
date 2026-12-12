import 'package:flutter/gestures.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:private_shelf/shared/widgets/text/markdown_style.dart';

void main() {
  testWidgets('互換ブリッジの下ではMarkdown本文を選択して操作メニューを開ける', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ja'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        // app.dartのbuilderと同じ橋渡し。
        // ignore: deprecated_member_use
        builder: (context, child) => MaterialUiCompatibilityBridge(
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Markdown(
              data: '選択できる本文',
              selectable: true,
              styleSheet: markdownStyleSheetFromTheme(Theme.of(context)),
            ),
          ),
        ),
      ),
    );

    final text = find.textContaining('選択できる本文', findRichText: true);
    await tester.longPressAt(
      tester.getTopLeft(text) + const Offset(8, 8),
      kind: PointerDeviceKind.touch,
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('コピー'), findsOneWidget);
  });
}
