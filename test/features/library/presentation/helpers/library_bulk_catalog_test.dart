import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/repositories/media_repository.dart';
import 'package:private_shelf/features/library/presentation/providers/library_selection_provider.dart';
import 'package:private_shelf/features/library/presentation/providers/library_view_model.dart';
import 'package:private_shelf/features/library/presentation/widgets/library_selection_menu.dart';

import '../../../../helpers/test_helpers.dart';

class _MockMediaRepository extends Mock implements MediaRepository {}

class _ItemsViewModel extends LibraryViewModel {
  _ItemsViewModel(this.items);
  final List<MediaItem> items;
  @override
  Future<List<MediaItem>> build() async => items;
}

/// I/O の待ち時間。この間に、購読のない autoDispose provider の破棄が走る。
const _ioDelay = Duration(milliseconds: 30);

Future<Result<T, AppError>> _io<T>(T value) =>
    Future.delayed(_ioDelay, () => Result<T, AppError>.success(value));

void _noChange(MediaCollection _) {}

void main() {
  setUpAll(() {
    registerFallbackValue(MediaCollection());
    registerFallbackValue(_noChange);
  });
  setUp(setupMockSharedPreferences);

  /// 選択中の項目を、実際の選択メニューから一括カタログ化する。
  ///
  /// [duringOperation] は、最初の項目の処理中に呼ぶ。
  Future<void> catalogifyFromMenu(
    WidgetTester tester, {
    void Function(LibrarySelectionNotifier selection)? duringOperation,
  }) async {
    final items = [
      for (var i = 1; i <= 3; i++)
        MediaItem()
          ..id = i
          ..path = 'library/$i.jpg'
          ..parentPath = 'library'
          ..type = MediaType.file,
    ];
    final shelves = {
      for (final item in items)
        item.path: MediaCollection()
          ..id = item.id
          ..path = item.path
          ..title = '${item.id}.jpg'
          ..alias = '別名${item.id}',
    };
    final saved = <String, MediaCollection>{};
    final repository = _MockMediaRepository();
    when(() => repository.getCollectionByPath(any())).thenAnswer(
      (invocation) =>
          _io<MediaCollection?>(shelves[invocation.positionalArguments.first]),
    );
    when(() => repository.getByPath(any()))
        .thenAnswer((_) => _io<MediaItem?>(null));
    when(() => repository.getByParentPath(any()))
        .thenAnswer((_) => _io<List<MediaItem>>(const []));
    when(() => repository.updateCollection(any(), any()))
        .thenAnswer((invocation) async {
          await Future<void>.delayed(_ioDelay);
          final shelf = shelves.values.singleWhere(
            (shelf) => shelf.id == invocation.positionalArguments.first,
          );
          (invocation.positionalArguments[1] as void Function(MediaCollection))(
            shelf,
          );
          saved[shelf.path] = shelf;
          return Result<MediaCollection, AppError>.success(shelf);
        });

    late WidgetRef ref;
    await tester.pumpWidget(
      createProviderApp(
        Consumer(
          builder: (context, widgetRef, _) {
            ref = widgetRef;
            // 画面と同じく、選択中だけメニューを出し、項目ごとの棚は監視しない。
            final selecting = widgetRef.watch(
              librarySelectionNotifierProvider.select((s) => s.isSelectionMode),
            );
            widgetRef.watch(libraryViewModelProvider);
            return selecting
                ? const LibrarySelectionMenu()
                : const SizedBox.shrink();
          },
        ),
        overrides: [
          libraryViewModelProvider.overrideWith(() => _ItemsViewModel(items)),
          mediaRepositoryProvider.overrideWith((ref) async => repository),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final selection = ref.read(librarySelectionNotifierProvider.notifier);
    selection.selectAll(items.map((item) => item.id));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.more_vert_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('それぞれカタログにする'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'それぞれカタログにする'));
    await tester.pump();
    expect(saved, isEmpty);
    duringOperation?.call(selection);
    for (var i = 0; i < 30; i++) {
      await tester.pump(_ioDelay);
    }
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(saved.keys, items.map((item) => item.path));
    expect(saved.values.map((shelf) => shelf.isCatalog), everyElement(isTrue));
    expect(saved.values.map((shelf) => shelf.alias), ['別名1', '別名2', '別名3']);
    expect(ref.read(librarySelectionNotifierProvider).selectedIds, isEmpty);
  }

  testWidgets('画面に出ていない項目の一括カタログ化は、最後まで進み既存の棚を引き継ぐ', (tester) async {
    await catalogifyFromMenu(tester);

    expect(find.text('3件をそれぞれカタログにしました'), findsOneWidget);
  });

  testWidgets('処理中に選択を解除してメニューが消えても、残りの項目までカタログ化する', (tester) async {
    await catalogifyFromMenu(
      tester,
      duringOperation: (selection) => selection.clearSelection(),
    );
  });
}
