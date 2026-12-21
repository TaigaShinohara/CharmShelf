import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/repositories/media_repository.dart';
import 'package:private_shelf/features/library/presentation/controllers/library_item_operation_controller.dart';

class _MockMediaRepository extends Mock implements MediaRepository {}

class _FakeMediaCollection extends Fake implements MediaCollection {}

void _noChange(MediaCollection _) {}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeMediaCollection());
    registerFallbackValue(_noChange);
  });

  test('undo applies once and never overwrites a later cover', () async {
    final repository = _MockMediaRepository();
    final container = ProviderContainer(
      overrides: [
        mediaRepositoryProvider.overrideWith((ref) async => repository),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(
      libraryItemOperationControllerProvider.notifier,
    );
    final shelf = MediaCollection()
      ..id = 1
      ..path = 'library/trip'
      ..coverImagePath = 'old.jpg';
    final photo = MediaItem()
      ..parentPath = shelf.path
      ..path = 'library/trip/a.jpg'
      ..thumbnailPath = 'new.jpg';
    when(() => repository.getCollectionByPath(shelf.path))
        .thenAnswer((_) async => Result.success(shelf));
    when(() => repository.updateCollection(1, any())).thenAnswer((
      invocation,
    ) async {
      final update =
          invocation.positionalArguments.last as void Function(MediaCollection);
      try {
        update(shelf);
      } catch (_) {
        return Result.failure(AppError.validation('stale'));
      }
      return Result.success(shelf);
    });
    final change = await controller.setAsFolderCover(photo);
    expect(shelf.coverImagePath, 'new.jpg');
    expect(await change!.undo(), isTrue);
    expect(shelf.coverImagePath, 'old.jpg');
    final next = await controller.setAsFolderCover(photo);
    shelf.coverImagePath = 'later.jpg';
    expect(await next!.undo(), isFalse);
    expect(shelf.coverImagePath, 'later.jpg');
  });

  test('表紙設定で別パスの上位カタログを更新しない', () async {
    final repository = _MockMediaRepository();
    final ancestor = MediaCollection()
      ..path = 'library/parent'
      ..title = 'parent'
      ..coverImagePath = 'thumbnails/original.jpg';
    final item = MediaItem()
      ..path = 'library/parent/child/selected.jpg'
      ..parentPath = 'library/parent/child'
      ..thumbnailPath = 'thumbnails/selected.jpg'
      ..type = MediaType.file
      ..sourceType = MediaSourceType.localCopy;

    when(() => repository.getCollectionByPath(item.parentPath!))
        .thenAnswer((_) async => Result.success(ancestor));
    final savedCollections = <MediaCollection>[];
    when(() => repository.saveCollection(captureAny()))
        .thenAnswer((invocation) async {
          savedCollections.add(
            invocation.positionalArguments.first as MediaCollection,
          );
          return Result.success(null);
        });
    final container = ProviderContainer(
      overrides: [
        mediaRepositoryProvider.overrideWith((ref) async => repository),
      ],
    );
    addTearDown(container.dispose);

    await container
        .read(libraryItemOperationControllerProvider.notifier)
        .setAsFolderCover(item);

    expect(savedCollections, hasLength(1));
    expect(savedCollections.single.path, item.parentPath);
    expect(savedCollections.single.coverImagePath, item.thumbnailPath);
    expect(ancestor.coverImagePath, 'thumbnails/original.jpg');
  });
  group('非表示の項目を表紙にするとき', () {
    late _MockMediaRepository repository;
    late ProviderContainer container;
    late List<MediaCollection> savedCollections;

    MediaItem hiddenImage() => MediaItem()
      ..path = 'library/folder/hidden.jpg'
      ..parentPath = 'library/folder'
      ..thumbnailPath = 'thumbnails/hidden.jpg'
      ..isHidden = true
      ..type = MediaType.file
      ..sourceType = MediaSourceType.localCopy;

    setUp(() {
      repository = _MockMediaRepository();
      savedCollections = [];
      when(() => repository.saveCollection(any()))
          .thenAnswer((invocation) async {
            savedCollections.add(
              invocation.positionalArguments.first as MediaCollection,
            );
            return Result.success(null);
          });
      container = ProviderContainer(
        overrides: [
          mediaRepositoryProvider.overrideWith((ref) async => repository),
        ],
      );
      addTearDown(container.dispose);
    });

    Future<void> setCover(MediaItem item) => container
        .read(libraryItemOperationControllerProvider.notifier)
        .setAsFolderCover(item);

    final refusedAsHiddenCover = throwsA(
      isA<AppError>().having(
        (error) => error.isHiddenCoverOnShownFolder,
        'isHiddenCoverOnShownFolder',
        isTrue,
      ),
    );

    test('非表示にしていないフォルダの表紙にはしない', () async {
      final folder = MediaCollection()
        ..path = 'library/folder'
        ..coverImagePath = 'thumbnails/shown.jpg';
      when(() => repository.getCollectionByPath('library/folder'))
          .thenAnswer((_) async => Result.success(folder));

      await expectLater(setCover(hiddenImage()), refusedAsHiddenCover);
      expect(savedCollections, isEmpty);
      expect(folder.coverImagePath, 'thumbnails/shown.jpg');
    });

    test('カタログのないフォルダでも、フォルダが非表示でなければ止める', () async {
      when(() => repository.getCollectionByPath('library/folder'))
          .thenAnswer((_) async => Result.success(null));
      when(() => repository.getByPath('library/folder')).thenAnswer(
        (_) async => Result.success(
          MediaItem()
            ..path = 'library/folder'
            ..type = MediaType.folder,
        ),
      );

      await expectLater(setCover(hiddenImage()), refusedAsHiddenCover);
      expect(savedCollections, isEmpty);
    });

    test('フォルダも非表示なら表紙にする', () async {
      final folder = MediaCollection()
        ..path = 'library/folder'
        ..isHidden = true;
      when(() => repository.getCollectionByPath('library/folder'))
          .thenAnswer((_) async => Result.success(folder));
      when(() => repository.updateCollection(folder.id, any()))
          .thenAnswer((invocation) async {
            (invocation.positionalArguments[1]
                as void Function(MediaCollection))(folder);
            return Result.success(folder);
          });

      await setCover(hiddenImage());

      verify(() => repository.updateCollection(folder.id, any())).called(1);
      expect(savedCollections, isEmpty);
      expect(folder.coverImagePath, 'thumbnails/hidden.jpg');
    });
  });
}
