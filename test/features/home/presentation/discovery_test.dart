import 'package:private_shelf/features/home/presentation/widgets/home_discovery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';

void main() {
  test('oldest first, unique, visible and outside recent history', () {
    final now = DateTime(2026, 12, 1);
    MediaItem work(String path, int days) {
      final item = MediaItem()..path = path;
      item.collection.value = MediaCollection()
        ..path = path
        ..isCatalog = true
        ..lastViewedAt = now.subtract(Duration(days: days));
      return item;
    }

    final items = [
      work('old', 8),
      work('old', 8),
      work('older', 30),
      work('recent', 22),
      work('new', 3),
      work('hidden', 60)..isHidden = true,
    ];
    expect(revisitWorks(items, {'recent'}, now).map((e) => e.path), [
      'older',
      'old',
    ]);
  });
}
