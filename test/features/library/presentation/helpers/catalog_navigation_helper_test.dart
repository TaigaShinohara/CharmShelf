import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_filter.dart';
import 'package:private_shelf/features/library/domain/models/viewer_source_context.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/presentation/helpers/catalog_navigation_helper.dart';

MediaItem _item(int id, MediaType type) => MediaItem()
  ..id = id
  ..path = 'catalog/$id'
  ..type = type;

void main() {
  test('history preserves the requested file and visible catalog order', () {
    final file = _item(7, MediaType.file)..parentPath = 'catalog';
    final parent = MediaCollection()
      ..path = 'catalog'
      ..isCatalog = true
      ..lastViewedItemId = 2;
    final source = shelfFileSource(file, parent, SortOrder.nameAsc)!;
    expect(source.kind, ViewerSourceKind.catalog);
    expect(source.customItems!.single.id, 7);
    expect(source.catalogFilter!.sortOrder, SortOrder.nameAsc);
    expect(source.catalogFilter!.isHidden, isFalse);
    expect(source.catalogFilter!.isArchived, isFalse);
    expect(
      shelfFileSource(file, null, SortOrder.nameAsc)!.kind,
      ViewerSourceKind.single,
    );
    parent.isArchived = true;
    expect(shelfFileSource(file, parent, SortOrder.nameAsc), isNull);
  });

  test('前回閲覧したファイルを初期表示に選ぶ', () {
    final items = [
      _item(1, MediaType.folder),
      _item(2, MediaType.file),
      _item(3, MediaType.file),
    ];

    expect(selectCatalogInitialItem(items, 3)?.id, 3);
  });

  test('前回位置がない場合は先頭ファイルを選ぶ', () {
    final items = [
      _item(1, MediaType.folder),
      _item(2, MediaType.file),
      _item(3, MediaType.file),
    ];

    expect(selectCatalogInitialItem(items, 99)?.id, 2);
    expect(selectCatalogInitialItem(items, null)?.id, 2);
  });

  test('ファイルがない場合は初期表示を選ばない', () {
    expect(
      selectCatalogInitialItem([_item(1, MediaType.folder)], null),
      isNull,
    );
  });
}
