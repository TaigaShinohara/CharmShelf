import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/core/providers/path_provider.dart';
import 'package:private_shelf/features/home/presentation/providers/home_library_items_provider.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/presentation/providers/library_view_model.dart';
import 'package:private_shelf/features/library/presentation/screens/library_screen.dart';

import '../../../../helpers/test_helpers.dart';

class _Shelf extends LibraryViewModel {
  @override
  FutureOr<List<MediaItem>> build() => <MediaItem>[];
}

void main() {
  Future<void> open(WidgetTester tester, List<MediaItem> items) async {
    setupMockSharedPreferences();
    await tester.pumpWidget(
      createProviderApp(
        const LibraryScreen(),
        overrides: [
          homeLibraryItemsProvider.overrideWith((_) => Stream.value(items)),
          libraryViewModelProvider.overrideWith(_Shelf.new),
          appDocumentsPathSyncProvider.overrideWith((_) => '/tmp'),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  }

  final guide = find.byKey(const ValueKey('tutorial-card-normal'));

  testWidgets('空の棚では取り込みの操作に案内を重ねない', (tester) async {
    await open(tester, []);
    expect(guide, findsNothing);
  });

  testWidgets('最初の作品が入ったら探し方だけを案内する', (tester) async {
    await open(tester, [MediaItem()..path = 'library/first']);
    expect(guide, findsOneWidget);
  });
}
