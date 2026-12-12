// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_progress_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// ライブラリ（内部・外部）の同期・インポート状態を管理するプロバイダー。
///
/// 操作コントローラは、この notifier を read して処理の最後まで使い続ける。
/// 進捗を表示する画面が開かれていないときに autoDispose で破棄されると、
/// 処理の途中で UnmountedRefException になるため、アプリの寿命の間だけ保持する。
/// 各操作は開始時に reset() するので、前回の状態は持ち越さない。

@ProviderFor(SyncProgressNotifier)
final syncProgressNotifierProvider = SyncProgressNotifierProvider._();

/// ライブラリ（内部・外部）の同期・インポート状態を管理するプロバイダー。
///
/// 操作コントローラは、この notifier を read して処理の最後まで使い続ける。
/// 進捗を表示する画面が開かれていないときに autoDispose で破棄されると、
/// 処理の途中で UnmountedRefException になるため、アプリの寿命の間だけ保持する。
/// 各操作は開始時に reset() するので、前回の状態は持ち越さない。
final class SyncProgressNotifierProvider
    extends $NotifierProvider<SyncProgressNotifier, SyncProgress> {
  /// ライブラリ（内部・外部）の同期・インポート状態を管理するプロバイダー。
  ///
  /// 操作コントローラは、この notifier を read して処理の最後まで使い続ける。
  /// 進捗を表示する画面が開かれていないときに autoDispose で破棄されると、
  /// 処理の途中で UnmountedRefException になるため、アプリの寿命の間だけ保持する。
  /// 各操作は開始時に reset() するので、前回の状態は持ち越さない。
  SyncProgressNotifierProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'syncProgressNotifierProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$syncProgressNotifierHash();

  @$internal
  @override
  SyncProgressNotifier create() => SyncProgressNotifier();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SyncProgress value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SyncProgress>(value),
    );
  }
}

String _$syncProgressNotifierHash() =>
    r'5adcd2fa3adcc0dc99b11226c17640f80a853abd';

/// ライブラリ（内部・外部）の同期・インポート状態を管理するプロバイダー。
///
/// 操作コントローラは、この notifier を read して処理の最後まで使い続ける。
/// 進捗を表示する画面が開かれていないときに autoDispose で破棄されると、
/// 処理の途中で UnmountedRefException になるため、アプリの寿命の間だけ保持する。
/// 各操作は開始時に reset() するので、前回の状態は持ち越さない。

abstract class _$SyncProgressNotifier extends $Notifier<SyncProgress> {
  SyncProgress build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<SyncProgress, SyncProgress>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<SyncProgress, SyncProgress>,
              SyncProgress,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
