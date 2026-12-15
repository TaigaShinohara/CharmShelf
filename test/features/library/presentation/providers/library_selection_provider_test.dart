import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/riverpod.dart';
import 'package:private_shelf/features/library/domain/models/media_filter.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/presentation/providers/library_selection_provider.dart';
import 'package:private_shelf/features/library/presentation/providers/media_filter_provider.dart';
import 'package:private_shelf/features/library/presentation/providers/secret_mode_provider.dart';
import 'package:private_shelf/features/settings/presentation/providers/app_mode_provider.dart';

class _SecretMode extends SecretMode {
  @override
  FutureOr<bool> build() => false;
}

void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [secretModeProvider.overrideWith(_SecretMode.new)],
    );
    // 画面の選択バーと同じく、選択状態は監視されている。
    container.listen(librarySelectionNotifierProvider, (_, _) {});
  });

  tearDown(() => container.dispose());

  MediaFilterNotifier filterNotifier() =>
      container.read(mediaFilterNotifierProvider(AppMode.internal).notifier);

  LibrarySelectionState selection() =>
      container.read(librarySelectionNotifierProvider);

  void select() => container
      .read(librarySelectionNotifierProvider.notifier)
      .selectAll([1, 2, 3, 4, 5]);

  final changes = <String, void Function(MediaFilterNotifier)>{
    'フォルダを移る': (f) => f.updateParentPath('library/other'),
    '検索語を変える': (f) => f.updateSearchQuery('cat'),
    '検索対象を変える': (f) => f.updateSearchTarget(SearchTarget.catalogsOnly),
    '検索を開いているフォルダに限る': (f) => f.updateSearchWithinParent(true),
    'ティアで絞る': (f) => f.updateTiers([1]),
    'タグで絞る': (f) => f.updateTagIds([1]),
    'お気に入りで絞る': (f) => f.updateIsFavorite(true),
    'タグの有無で絞る': (f) => f.updateHasTags(false),
    '種別で絞る': (f) => f.updateMediaTypes([MediaType.folder]),
    'カタログだけ表示する': (f) => f.updateOnlyCatalogs(true),
    // 読み込み済みの範囲が変わり、選んだ項目が表示から外れうる。
    '並び順を変える': (f) => f.updateSortOrder(SortOrder.nameAsc),
  };

  for (final MapEntry(key: name, value: change) in changes.entries) {
    test('$nameと選択を解除する', () {
      select();

      change(filterNotifier());

      expect(selection().selectedIds, isEmpty);
      expect(selection().isSelectionMode, isFalse);
    });
  }

  test('表示条件が変わらない操作では選択を残す', () {
    select();

    filterNotifier()
      ..updateSearchQuery('  ')
      ..updateOnlyCatalogs(false)
      ..updateTiers(null);

    expect(selection().selectedIds, {1, 2, 3, 4, 5});
    expect(selection().isSelectionMode, isTrue);
  });

  test('条件を変えた後に選び直した項目は残る', () {
    select();
    filterNotifier().updateTiers([1]);

    container
        .read(librarySelectionNotifierProvider.notifier)
        .toggleSelection(9);

    expect(selection().selectedIds, {9});
  });
}
