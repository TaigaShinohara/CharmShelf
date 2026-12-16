import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/core/services/private_storage_service.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/presentation/controllers/library_item_operation_controller.dart';
import 'package:private_shelf/features/library/presentation/providers/player_notifier.dart';
import 'package:private_shelf/features/library/presentation/widgets/action_sheet/controllers/library_action_sheet_controller.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';

class _Files extends Mock implements FileService {}

class _Player extends PlayerNotifier {
  _Player(this.item);

  final MediaItem item;

  @override
  PlayerState build() => PlayerState(currentItem: item);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late Isar isar;
  late IsarMediaRepository repository;

  setUpAll(() => registerFallbackValue(File('')));

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('stale_item_ui_');
    PrivateStorageService.resetForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => directory.path,
        );
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: directory.path,
      name: 'stale_item_ui_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    PrivateStorageService.resetForTesting();
    if (isar.isOpen) await isar.close();
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  // 画面へ渡した後に、別の処理が変える項目。
  MediaItem createStale() {
    final id = isar.writeTxnSync(
      () => isar.mediaItems.putSync(
        MediaItem()
          ..uid = 'stale'
          ..path = 'library/clip.mp4'
          ..parentPath = 'library'
          ..addedAt = DateTime(2026)
          ..updatedAt = DateTime(2026),
      ),
    );
    return isar.mediaItems.getSync(id)!;
  }

  void changeElsewhere(int id) => isar.writeTxnSync(() {
    final current = isar.mediaItems.getSync(id)!..isHidden = true;
    isar.mediaItems.putSync(current);
  });

  void delete(int id) =>
      isar.writeTxnSync(() => isar.mediaItems.deleteSync(id));

  ProviderContainer containerWith({FileService? files, MediaItem? playing}) {
    final container = ProviderContainer(
      overrides: [
        mediaRepositoryProvider.overrideWith((ref) async => repository),
        if (files != null) fileServiceProvider.overrideWithValue(files),
        if (playing != null)
          playerNotifierProvider.overrideWith(() => _Player(playing)),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('プレイヤーのサムネイル設定', () {
    Future<PlayerNotifier> player(MediaItem item) async {
      final container = containerWith(playing: item);
      final subscription = container.listen(playerNotifierProvider, (_, _) {});
      addTearDown(subscription.close);
      return container.read(playerNotifierProvider.notifier);
    }

    test('再生中に変わった項目の内容を消さない', () async {
      final stale = createStale();
      final subject = await player(stale);
      changeElsewhere(stale.id);

      final result = await subject.updateThumbnailWithPath('thumbs/new.jpg');

      expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
      final saved = (await isar.mediaItems.get(stale.id))!;
      expect(saved.thumbnailPath, 'thumbs/new.jpg');
      expect(saved.isHidden, isTrue);
    });

    test('再生中に削除された項目を復活させない', () async {
      final stale = createStale();
      final subject = await player(stale);
      delete(stale.id);

      final result = await subject.updateThumbnailWithPath('thumbs/new.jpg');

      expect(result.isFailure, isTrue);
      expect(await isar.mediaItems.count(), 0);
    });
  });

  group('必要時のサムネイル生成', () {
    Future<void> generate(MediaItem stale, void Function() meanwhile) async {
      final files = _Files();
      when(() => files.generateThumbnail(any(), timeMs: any(named: 'timeMs')))
          .thenAnswer((_) async {
            meanwhile();
            return Result.success('thumbs/generated.jpg');
          });
      final container = containerWith(files: files);
      await container
          .read(libraryItemOperationControllerProvider.notifier)
          .ensureThumbnail(stale);
    }

    test('生成の間に変わった項目の内容を消さない', () async {
      final stale = createStale();

      await generate(stale, () => changeElsewhere(stale.id));

      final saved = (await isar.mediaItems.get(stale.id))!;
      expect(saved.thumbnailPath, 'thumbs/generated.jpg');
      expect(saved.isHidden, isTrue);
    });

    test('生成の間に削除された項目を復活させない', () async {
      final stale = createStale();

      await generate(stale, () => delete(stale.id));

      expect(await isar.mediaItems.count(), 0);
    });
  });

  group('項目のお気に入り', () {
    Future<(LibraryActionSheetController, BuildContext)> mount(
      WidgetTester tester,
    ) async {
      late LibraryActionSheetController controller;
      late BuildContext context;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mediaRepositoryProvider.overrideWith((ref) async => repository),
          ],
          child: MaterialApp(
            locale: const Locale('ja'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Consumer(
                builder: (builderContext, ref, _) {
                  context = builderContext;
                  controller = LibraryActionSheetController(ref);
                  return const SizedBox();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (controller, context);
    }

    testWidgets('押してから保存するまでに変わった項目の内容を消さない', (tester) async {
      final stale = createStale();
      final (controller, context) = await mount(tester);

      await tester.runAsync(() async {
        final entered = Completer<void>();
        final release = Completer<void>();
        final blocker = isar.writeTxn(() async {
          entered.complete();
          await release.future;
          final current = (await isar.mediaItems.get(stale.id))!
            ..isHidden = true;
          await isar.mediaItems.put(current);
        });
        await entered.future;
        final running = controller.toggleItemFavorite(context, stale);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        release.complete();
        await blocker;
        await running;
      });

      final saved = isar.mediaItems.getSync(stale.id)!;
      expect(saved.isFavorite, isTrue);
      expect(saved.isHidden, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('削除された項目を復活させない', (tester) async {
      final stale = createStale();
      final (controller, context) = await mount(tester);
      delete(stale.id);

      await tester.runAsync(
        () => controller.toggleItemFavorite(context, stale),
      );

      expect(isar.mediaItems.countSync(), 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  });
}
