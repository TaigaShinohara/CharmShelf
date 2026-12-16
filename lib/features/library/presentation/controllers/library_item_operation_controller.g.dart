// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'library_item_operation_controller.dart';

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

@ProviderFor(LibraryItemOperationController)
final libraryItemOperationControllerProvider =
    LibraryItemOperationControllerProvider._();

/// 状態を持たない命令用のコントローラなので、アプリの寿命の間だけ保持する。
///
/// keepAlive の LibraryViewModel や画面は、このコントローラを監視せずに read して
/// await する。autoDispose のままだと、I/O の途中で破棄されて後続の ref 操作が
/// UnmountedRefException になり、削除や移動が途中で失敗する。
final class LibraryItemOperationControllerProvider
    extends $NotifierProvider<LibraryItemOperationController, void> {
  /// 状態を持たない命令用のコントローラなので、アプリの寿命の間だけ保持する。
  ///
  /// keepAlive の LibraryViewModel や画面は、このコントローラを監視せずに read して
  /// await する。autoDispose のままだと、I/O の途中で破棄されて後続の ref 操作が
  /// UnmountedRefException になり、削除や移動が途中で失敗する。
  LibraryItemOperationControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'libraryItemOperationControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$libraryItemOperationControllerHash();

  @$internal
  @override
  LibraryItemOperationController create() => LibraryItemOperationController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$libraryItemOperationControllerHash() =>
    r'f8e67226d5c135d26df98719fb1759f1b3f68f50';

/// 状態を持たない命令用のコントローラなので、アプリの寿命の間だけ保持する。
///
/// keepAlive の LibraryViewModel や画面は、このコントローラを監視せずに read して
/// await する。autoDispose のままだと、I/O の途中で破棄されて後続の ref 操作が
/// UnmountedRefException になり、削除や移動が途中で失敗する。

abstract class _$LibraryItemOperationController extends $Notifier<void> {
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
