import 'package:private_shelf/features/library/presentation/helpers/catalog_visibility_confirmation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/presentation/screens/charm_shelf.dart';

void main() {
  test('only inherited descendants are released and counted as such', () {
    final root = MediaCollection()..uid = 'parent';
    final items = [
      MediaItem()
        ..isHidden = true
        ..hiddenByCatalog = 'parent',
      MediaItem()
        ..isHidden = true
        ..isTrashed = true,
      MediaItem()
        ..isArchived = true
        ..archivedByCatalog = 'other',
      MediaItem(),
    ];
    expect(releaseCounts(root, items, archive: false), (release: 1, keep: 1));
    expect(releaseCounts(root, items, archive: true), (release: 0, keep: 1));
  });

  test('discovery rejects private, unavailable and non-catalog entries', () {
    final item = MediaItem()..path = 'library/trip';
    final catalog = MediaCollection()
      ..path = item.path
      ..isCatalog = true;
    item.collection.value = catalog;
    expect(canBrowseCatalog(item), isTrue);
    for (final toggle in <void Function(bool)>[
      (v) => item.isHidden = v,
      (v) => item.isTrashed = v,
      (v) => item.isArchived = v,
      (v) => item.isMissing = v,
      (v) => catalog.isHidden = v,
      (v) => catalog.isArchived = v,
      (v) => catalog.isTrashed = v,
      (v) => catalog.isCatalog = !v,
    ]) {
      toggle(true);
      expect(canBrowseCatalog(item), isFalse);
      toggle(false);
    }
  });
}
