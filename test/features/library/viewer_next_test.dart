import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/presentation/widgets/viewer/media_viewer_bottom_overlay.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';

void main() {
  testWidgets('audio advance and reading direction are independent', (
    tester,
  ) async {
    int index = 0;
    bool changed = false;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Stack(
            children: [
              MediaViewerBottomOverlay(
                totalPages: 2,
                currentIndex: 0,
                totalFiles: 2,
                currentFileIndex: 0,
                splitSide: null,
                nextItem: MediaItem()..path = 'book.m4a',
                onPageChanged: (i) => index = i,
                onPageDirectionChanged: () => changed = true,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('viewer-next-page')));
    expect(index, 1);
    expect(changed, isFalse);
    await tester.tap(
      find.byKey(const ValueKey('viewer-toggle-page-direction')),
    );
    expect(changed, isTrue);
  });
}
