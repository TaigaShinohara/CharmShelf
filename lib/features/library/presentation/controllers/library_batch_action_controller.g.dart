// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'library_batch_action_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// 状態を持たない命令用のコントローラなので、アプリの寿命の間だけ保持する。
///
/// keepAlive の LibraryViewModel や画面は、このコントローラを監視せずに read して
/// await する。autoDispose のままだと、I/O の途中で破棄されて後続の ref 操作が
/// UnmountedRefException になり、削除や移動が途中で失敗する。

@ProviderFor(LibraryBatchActionController)
final libraryBatchActionControllerProvider =
    LibraryBatchActionControllerProvider._();

/// 状態を持たない命令用のコントローラなので、アプリの寿命の間だけ保持する。
///
/// keepAlive の LibraryViewModel や画面は、このコントローラを監視せずに read して
/// await する。autoDispose のままだと、I/O の途中で破棄されて後続の ref 操作が
/// UnmountedRefException になり、削除や移動が途中で失敗する。
final class LibraryBatchActionControllerProvider
    extends $NotifierProvider<LibraryBatchActionController, void> {
  /// 状態を持たない命令用のコントローラなので、アプリの寿命の間だけ保持する。
  ///
  /// keepAlive の LibraryViewModel や画面は、このコントローラを監視せずに read して
  /// await する。autoDispose のままだと、I/O の途中で破棄されて後続の ref 操作が
  /// UnmountedRefException になり、削除や移動が途中で失敗する。
  LibraryBatchActionControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'libraryBatchActionControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$libraryBatchActionControllerHash();

  @$internal
  @override
  LibraryBatchActionController create() => LibraryBatchActionController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$libraryBatchActionControllerHash() =>
    r'17f92704881131d7b5bae739ec8f2c22d83f0465';

/// 状態を持たない命令用のコントローラなので、アプリの寿命の間だけ保持する。
///
/// keepAlive の LibraryViewModel や画面は、このコントローラを監視せずに read して
/// await する。autoDispose のままだと、I/O の途中で破棄されて後続の ref 操作が
/// UnmountedRefException になり、削除や移動が途中で失敗する。

abstract class _$LibraryBatchActionController extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
