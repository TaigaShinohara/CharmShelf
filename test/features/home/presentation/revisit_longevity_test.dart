import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/features/library/presentation/screens/charm_shelf.dart';
import 'package:private_shelf/features/home/presentation/widgets/home_discovery.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';

void main() {
  test('5,000 works over 90 local days respect visibility and deferrals', () {
    final start = DateTime(2026, 1, 1);
    final works = List.generate(5000, (i) {
      final item = MediaItem()
        ..id = i + 1
        ..uid = 'sample-$i'
        ..path = 'library/sample-$i'
        ..isHidden = i % 7 == 0
        ..isArchived = i % 11 == 0;
      item.collection.value = MediaCollection()
        ..path = item.path
        ..isCatalog = true
        ..lastViewedAt = start.subtract(Duration(days: 8 + i))
        ..isTrashed = i % 13 == 0;
      return item;
    });
    final seen = <String>{};
    final timer = Stopwatch()..start();
    for (var day = 0; day < 90; day++) {
      final now = DateTime(2026, 1, 1 + day);
      final picks = revisitWorks(works, {}, now, deferred: {'sample-4999'});
      expect(picks, hasLength(2));
      for (final item in picks) {
        expect(item.uid, isNot('sample-4999'));
        expect(canBrowseCatalog(item), isTrue);
        expect(seen.add(item.path), isTrue);
      }
    }
    timer.stop();
    // This measures in-memory selection, not storage, decoding or rendering.
    // ignore: avoid_print
    print('revisit 5000 x 90 elapsed ms = ${timer.elapsedMilliseconds}');
  });
  test('a single eligible work rests between suggestions', () {
    final item = MediaItem()..path = 'library/alone';
    item.collection.value = MediaCollection()
      ..path = item.path
      ..isCatalog = true
      ..lastViewedAt = DateTime(2025);
    final offered = List.generate(
      30,
      (i) => revisitWorks([item], {}, DateTime(2026, 1, i + 1)).isNotEmpty,
    );
    expect(offered.where((v) => v), hasLength(10));
    for (var i = 1; i < offered.length; i++) {
      expect(offered[i] && offered[i - 1], isFalse);
    }
  });
}
