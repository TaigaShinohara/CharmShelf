import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart' hide Collection;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'package:private_shelf/core/providers/isar_provider.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/reference_migration.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/domain/models/viewing_history.dart';

class _PathProvider extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  _PathProvider(this.path);
  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

/// 移行済みの印を保存できない端末を再現する。
class _UnwritableStore extends InMemorySharedPreferencesStore {
  _UnwritableStore() : super.empty();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      false;
}

/// アプリが起動時に使う `isarProvider` で、実際にDBを開く。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late SharedPreferencesStorePlatform originalStore;
  final date = DateTime.utc(2026, 10, 2, 11);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('isar_upgrade_');
    PathProviderPlatform.instance = _PathProvider(directory.path);
    originalStore = SharedPreferencesStorePlatform.instance;
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    await Isar.getInstance()?.close();
    SharedPreferencesStorePlatform.instance = originalStore;
    await directory.delete(recursive: true);
  });

  Future<Isar> openThroughProvider() {
    final container = ProviderContainer(retry: (_, _) => null);
    addTearDown(container.dispose);
    final subscription = container.listen(isarProvider.future, (_, _) {});
    return subscription.read();
  }

  /// 閲覧履歴と参照移行のコレクションが無かった形のDBを作る。
  /// 棚に入っていない項目が1件ある。
  Future<void> seedOlderDatabase() async {
    final old = await Isar.open([
      MediaItemSchema,
      MediaCollectionSchema,
      TagSchema,
      TagFacetSchema,
      StorageRefSchema,
    ], directory: directory.path);
    await old.writeTxn(() async {
      final tag = Tag()
        ..name = 'family'
        ..key = Tag.buildKey(null, 'family')
        ..createdAt = date;
      await old.tags.put(tag);
      final linked = MediaItem()
        ..uid = 'linked-uid'
        ..path = 'library/linked.jpg'
        ..addedAt = date
        ..updatedAt = date;
      final unowned = MediaItem()
        ..uid = 'unowned-uid'
        ..path = 'library/unowned.jpg'
        ..addedAt = date
        ..updatedAt = date;
      await old.mediaItems.putAll([linked, unowned]);
      final shelf = MediaCollection()
        ..uid = 'linked-shelf'
        ..path = linked.path
        ..title = 'linked.jpg'
        ..type = CollectionType.file
        ..createdAt = date
        ..updatedAt = date;
      final emptyShelf = MediaCollection()
        ..uid = 'unowned-shelf'
        ..path = unowned.path
        ..title = 'unowned.jpg'
        ..type = CollectionType.file
        ..createdAt = date
        ..updatedAt = date;
      await old.mediaCollections.putAll([shelf, emptyShelf]);
      shelf.items.add(linked);
      shelf.tags.add(tag);
      await shelf.items.save();
      await shelf.tags.save();
    });
    await old.close();
  }

  Future<List<String?>> itemsOf(Isar isar, String uid) async {
    final shelf = await isar.mediaCollections
        .filter()
        .uidEqualTo(uid)
        .findFirst();
    await shelf!.items.load();
    return [for (final item in shelf.items) item.uid];
  }

  test('新規の端末では、全てのコレクションを読み書きできる状態で開く', () async {
    final isar = await openThroughProvider();

    expect(await isar.mediaItems.count(), 0);
    expect(await isar.mediaCollections.count(), 0);
    expect(await isar.tags.count(), 0);
    expect(await isar.tagFacets.count(), 0);
    expect(await isar.storageRefs.count(), 0);
    expect(await isar.viewingHistorys.count(), 0);
    expect(await isar.referenceMigrations.count(), 0);
  });

  test('古い形のDBは、項目・棚・タグを保ったまま今の形で開く', () async {
    await seedOlderDatabase();

    final isar = await openThroughProvider();

    expect(await isar.mediaItems.count(), 2);
    expect(await isar.mediaCollections.count(), 2);
    final tag = await isar.tags.where().findFirst();
    expect(tag!.name, 'family');
    expect(await itemsOf(isar, 'linked-shelf'), ['linked-uid']);
    final shelf = await isar.mediaCollections
        .filter()
        .uidEqualTo('linked-shelf')
        .findFirst();
    await shelf!.tags.load();
    expect(shelf.tags.map((tag) => tag.name), ['family']);
    // 開くときのデータ移行で、棚に入っていなかった項目がつながる。
    expect(await itemsOf(isar, 'unowned-shelf'), ['unowned-uid']);
    // 増えたコレクションは空で、書き込める。
    expect(await isar.viewingHistorys.count(), 0);
    expect(await isar.referenceMigrations.count(), 0);
    await isar.writeTxn(
      () => isar.viewingHistorys.put(
        ViewingHistory()
          ..itemUid = 'linked-uid'
          ..openedAt = date,
      ),
    );
    expect(await isar.viewingHistorys.count(), 1);
  });

  test('データ移行が失敗したらDBを閉じ、次の起動でやり直す', () async {
    await seedOlderDatabase();
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = _UnwritableStore();

    await expectLater(openThroughProvider(), throwsA(anything));
    expect(Isar.getInstance(), isNull);

    SharedPreferences.setMockInitialValues({});
    final isar = await openThroughProvider();
    expect(await isar.mediaItems.count(), 2);
    expect(await itemsOf(isar, 'unowned-shelf'), ['unowned-uid']);
  });
}
