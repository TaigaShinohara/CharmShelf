import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/presentation/widgets/work_artwork.dart';

void main() {
  test('playback titles keep meaningful dots and respect the file alias', () {
    final item = MediaItem()..path = 'library/A/Vol.2_Night.m4a';
    final parent = MediaCollection()
      ..path = 'library/A'
      ..alias = 'Album';
    expect(workTitle(item, parent), 'Vol.2 Night');
    final direct = MediaCollection()
      ..path = item.path
      ..alias = 'Listening';
    expect(workTitle(item, direct), 'Listening');
  });
}
