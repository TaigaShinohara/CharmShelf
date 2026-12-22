import 'package:private_shelf/features/home/presentation/widgets/home_discovery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';

void main() {
  test(
    'large shelves rotate by day and do not offer hidden or archived works',
    () {
      final now = DateTime(2026, 1, 1);
      final works = List.generate(2000, (i) {
        final w = MediaItem()..path = 'shelf/$i';
        w.collection.value = MediaCollection()
          ..isCatalog = true
          ..path = w.path
          ..lastViewedAt = DateTime(2025)
          ..isFavorite = i == 5;
        return w;
      });
      works[0].isArchived = true;
      works[1].isHidden = true;
      final first = revisitWorks(works, {}, now);
      expect(first.first, works[5]);
      expect(
        first,
        revisitWorks(works, {}, now.add(const Duration(hours: 18))),
      );
      final next = revisitWorks(works, {}, now.add(const Duration(days: 1)));
      expect(first.toSet().intersection(next.toSet()), isEmpty);
      expect(
        [...first, ...next].every((w) => !w.isHidden && !w.isArchived),
        isTrue,
      );
    },
  );
  test('oldest first, unique, visible and outside recent history', () {
    final now = DateTime(2026, 12, 1);
    MediaItem work(String path, int days) {
      final item = MediaItem()
        ..path = path
        ..uid = path;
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
    final first = revisitWorks(items, {'recent'}, now);
    final next = revisitWorks(items, {'recent'}, DateTime(2026, 12, 2));
    expect(first, hasLength(1));
    expect(
      [...first, ...next].map((item) => item.path),
      unorderedEquals(['older', 'old']),
    );
    expect(
      revisitWorks(
        items,
        {'recent'},
        now,
        deferred: {revisitKey(first.single)},
      ),
      isNot(contains(first.single)),
    );
  });
  test('deferred picks expire and malformed settings are ignored', () {
    final today = DateTime(2026, 12, 1);
    final end = DateTime(2026, 12, 8);
    final rows = ['${end.millisecondsSinceEpoch}:item', 'broken', 'x:bad'];
    expect(activeDeferrals(rows, today).keys, ['item']);
    expect(activeDeferrals(rows, end), isEmpty);
  });
}
