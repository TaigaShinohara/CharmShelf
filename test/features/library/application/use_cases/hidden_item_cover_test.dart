import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/features/library/application/use_cases/toggle_hidden_use_case.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/presentation/providers/collection_provider.dart';

/// 表示中のフォルダの表紙は通常モードでも見える。非表示にした項目や、
/// 非表示の項目が、そうしたフォルダの表紙に残らないことを確かめる。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late Isar isar;
  late IsarMediaRepository repository;
  var serial = 0;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('hidden_item_cover_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: directory.path,
      name: 'hidden_item_cover_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
  });

  tearDown(() async {
    await isar.close();
    await directory.delete(recursive: true);
  });

  MediaItem file(String path, {bool hidden = false, String? thumbnailPath}) =>
      MediaItem()
        ..uid = 'item-${serial++}'
        ..path = path
        ..parentPath = p.dirname(path)
        ..type = MediaType.file
        ..sourceType = MediaSourceType.localCopy
        ..thumbnailPath = thumbnailPath
        ..isHidden = hidden;

  MediaItem folderItem(String path) => MediaItem()
    ..uid = 'item-${serial++}'
    ..path = path
    ..type = MediaType.folder
    ..sourceType = MediaSourceType.localCopy;

  MediaCollection folder(
    String path, {
    String? cover,
    bool hidden = false,
    CollectionType type = CollectionType.folder,
  }) => MediaCollection()
    ..uid = 'collection-${serial++}'
    ..path = path
    ..title = p.basename(path)
    ..type = type
    ..coverImagePath = cover
    ..isHidden = hidden;

  Future<void> putAll(
    List<MediaItem> items, [
    List<MediaCollection> collections = const [],
  ]) => isar.writeTxn(() async {
    await isar.mediaItems.putAll(items);
    await isar.mediaCollections.putAll(collections);
  });

  Future<String?> coverOf(String path) async =>
      (await isar.mediaCollections.where().pathEqualTo(path).findFirst())
          ?.coverImagePath;

  group('項目を非表示にするとき', () {
    test('親フォルダの表紙になっていれば表紙を外す', () async {
      final video = file(
        'library/F/clip.mp4',
        thumbnailPath: '.thumbnails/clip.jpg',
      );
      final image = file('library/F/photo.jpg');
      await putAll(
        [video, image],
        [
          folder('library/F', cover: '.thumbnails/clip.jpg'),
          folder('library/G', cover: 'library/F/photo.jpg'),
        ],
      );

      final hideVideo = await ToggleHiddenUseCase(repository)
          .call(item: video, isHidden: true);
      expect(hideVideo.isSuccess, isTrue);
      expect(await coverOf('library/F'), isNull);
      expect((await isar.mediaItems.get(video.id))!.isHidden, isTrue);

      // 親でないフォルダの表紙は、その項目を指していても変えない。
      await ToggleHiddenUseCase(repository).call(item: image, isHidden: true);
      expect(await coverOf('library/G'), 'library/F/photo.jpg');
    });

    test('表紙でない項目や、親も非表示のときは表紙を変えない', () async {
      final other = file('library/F/other.jpg');
      final insideHidden = file('library/H/cover.jpg');
      await putAll(
        [other, insideHidden],
        [
          folder('library/F', cover: 'library/F/cover.jpg'),
          folder('library/H', cover: 'library/H/cover.jpg', hidden: true),
        ],
      );

      await ToggleHiddenUseCase(repository).call(item: other, isHidden: true);
      await ToggleHiddenUseCase(repository)
          .call(item: insideHidden, isHidden: true);

      expect(await coverOf('library/F'), 'library/F/cover.jpg');
      expect(await coverOf('library/H'), 'library/H/cover.jpg');
    });

    test('非表示を解除しても表紙は変えない', () async {
      final image = file('library/F/photo.jpg', hidden: true);
      await putAll([image], [folder('library/F', cover: 'library/F/a.jpg')]);

      await ToggleHiddenUseCase(repository).call(item: image, isHidden: false);

      expect(await coverOf('library/F'), 'library/F/a.jpg');
      expect((await isar.mediaItems.get(image.id))!.isHidden, isFalse);
    });

    test('単体ファイルのカタログを非表示にすると、親フォルダの表紙から外す', () async {
      final book = file(
        'library/F/book.pdf',
        thumbnailPath: '.thumbnails/b.jpg',
      );
      final bookCatalog = folder(
        'library/F/book.pdf',
        cover: '.thumbnails/b.jpg',
        type: CollectionType.file,
      );
      await putAll(
        [book],
        [folder('library/F', cover: '.thumbnails/b.jpg'), bookCatalog],
      );

      final result = await ToggleHiddenUseCase(repository)
          .call(collection: bookCatalog, isHidden: true);

      expect(result.isSuccess, isTrue);
      expect(await coverOf('library/F'), isNull);
      expect((await isar.mediaItems.get(book.id))!.isHidden, isTrue);
      // 非表示にしたカタログ自身の表紙は、通常モードでは見えないので残す。
      expect(await coverOf('library/F/book.pdf'), '.thumbnails/b.jpg');
    });
  });

  group('カタログにするとき', () {
    late ProviderContainer container;

    setUp(() {
      container = ProviderContainer(
        overrides: [
          mediaRepositoryProvider.overrideWith((ref) async => repository),
        ],
      );
    });

    tearDown(() => container.dispose());

    Future<void> catalogify(String path) async {
      final provider = collectionNotifierProvider(path);
      final subscription = container.listen(provider, (_, _) {});
      addTearDown(subscription.close);
      await container.read(provider.future);
      await container.read(provider.notifier).catalogify();
    }

    test('新しく作るカタログの表紙に非表示の画像を選ばない', () async {
      await putAll([
        folderItem('library/F'),
        file('library/F/01_hidden.jpg', hidden: true),
        file('library/F/02_shown.jpg'),
      ]);

      await catalogify('library/F');

      expect(await coverOf('library/F'), 'library/F/02_shown.jpg');
    });

    test('表紙のないフォルダをカタログにするとき、非表示の画像を選ばない', () async {
      await putAll(
        [
          folderItem('library/F'),
          file('library/F/01_hidden.jpg', hidden: true),
          file('library/F/02_shown.jpg'),
        ],
        [folder('library/F')],
      );

      await catalogify('library/F');

      expect(await coverOf('library/F'), 'library/F/02_shown.jpg');
    });

    test('非表示のフォルダなら、非表示の画像も表紙にする', () async {
      await putAll(
        [
          folderItem('library/H')..isHidden = true,
          file('library/H/01_hidden.jpg', hidden: true),
        ],
        [folder('library/H', hidden: true)],
      );

      await catalogify('library/H');

      expect(await coverOf('library/H'), 'library/H/01_hidden.jpg');
    });
  });
}
