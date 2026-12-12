// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'library_import_controller.dart';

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

@ProviderFor(LibraryImportController)
final libraryImportControllerProvider = LibraryImportControllerProvider._();

/// 状態を持たない命令用のコントローラなので、アプリの寿命の間だけ保持する。
///
/// keepAlive の LibraryViewModel や画面は、このコントローラを監視せずに read して
/// await する。autoDispose のままだと、I/O の途中で破棄されて後続の ref 操作が
/// UnmountedRefException になり、削除や移動が途中で失敗する。
final class LibraryImportControllerProvider
    extends $NotifierProvider<LibraryImportController, void> {
  /// 状態を持たない命令用のコントローラなので、アプリの寿命の間だけ保持する。
  ///
  /// keepAlive の LibraryViewModel や画面は、このコントローラを監視せずに read して
  /// await する。autoDispose のままだと、I/O の途中で破棄されて後続の ref 操作が
  /// UnmountedRefException になり、削除や移動が途中で失敗する。
  LibraryImportControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'libraryImportControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$libraryImportControllerHash();

  @$internal
  @override
  LibraryImportController create() => LibraryImportController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$libraryImportControllerHash() =>
    r'c3d558c221516bdf8a5cfe5cb5b803f7454c266c';

/// 状態を持たない命令用のコントローラなので、アプリの寿命の間だけ保持する。
///
/// keepAlive の LibraryViewModel や画面は、このコントローラを監視せずに read して
/// await する。autoDispose のままだと、I/O の途中で破棄されて後続の ref 操作が
/// UnmountedRefException になり、削除や移動が途中で失敗する。

abstract class _$LibraryImportController extends $Notifier<void> {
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
