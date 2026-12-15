import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:private_shelf/shared/widgets/dialogs/selection_dialog.dart';

void main() {
  for (final (locale, selected) in [('en', 'Selected'), ('ja', '選択中')]) {
    testWidgets('selected option is announced in $locale', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: Locale(locale),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const AppSelectionDialog<int>(
              title: 'Title',
              selectedValue: 2,
              options: [
                SelectionOption(value: 1, title: 'First'),
                SelectionOption(value: 2, title: 'Second'),
              ],
            ),
          ),
        ),
      );

      expect(
        tester.getSemantics(find.bySemanticsLabel('Second')),
        isSemantics(label: 'Second', value: selected),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('First')),
        isSemantics(label: 'First', value: ''),
      );
      semantics.dispose();
    });
  }
}
