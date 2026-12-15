import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:private_shelf/features/library/presentation/providers/media_filter_provider.dart';
import 'package:private_shelf/features/settings/presentation/providers/app_mode_provider.dart';

part 'library_selection_provider.g.dart';

/// 複数選択状態のイミュータブルな状態データ
class LibrarySelectionState {
  final bool isSelectionMode;
  final Set<int> selectedIds;

  const LibrarySelectionState({
    this.isSelectionMode = false,
    this.selectedIds = const {},
  });

  int get selectedCount => selectedIds.length;
  bool isSelected(int id) => selectedIds.contains(id);

  LibrarySelectionState copyWith({
    bool? isSelectionMode,
    Set<int>? selectedIds,
  }) {
    return LibrarySelectionState(
      isSelectionMode: isSelectionMode ?? this.isSelectionMode,
      selectedIds: selectedIds ?? this.selectedIds,
    );
  }
}

@riverpod
class LibrarySelectionNotifier extends _$LibrarySelectionNotifier {
  @override
  LibrarySelectionState build() {
    // フォルダ・検索・絞り込み・並び順が変わると、選んだ項目が一覧から外れる。
    // 一括操作は一覧にある項目だけを対象にするため、選択を残すと件数だけが
    // 表示され、操作しても何も起きない。
    ref.listen(
      mediaFilterNotifierProvider(AppMode.internal),
      (_, _) => clearSelection(),
    );
    return const LibrarySelectionState();
  }

  void toggleSelectionMode() {
    final nextMode = !state.isSelectionMode;
    state = state.copyWith(
      isSelectionMode: nextMode,
      selectedIds: nextMode ? state.selectedIds : const {},
    );
  }

  void toggleSelection(int id) {
    final nextSelected = Set<int>.from(state.selectedIds);
    if (nextSelected.contains(id)) {
      nextSelected.remove(id);
      final nextMode = nextSelected.isNotEmpty && state.isSelectionMode;
      state = state.copyWith(
        isSelectionMode: nextMode,
        selectedIds: nextSelected,
      );
    } else {
      nextSelected.add(id);
      state = state.copyWith(isSelectionMode: true, selectedIds: nextSelected);
    }
  }

  void selectAll(Iterable<int> ids) {
    state = state.copyWith(
      isSelectionMode: true,
      selectedIds: Set<int>.from(ids),
    );
  }

  void deselectAll() {
    state = state.copyWith(selectedIds: const {});
  }

  void clearSelection() {
    state = const LibrarySelectionState();
  }
}
