// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'secret_mode_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(SecretMode)
final secretModeProvider = SecretModeProvider._();

final class SecretModeProvider
    extends $AsyncNotifierProvider<SecretMode, bool> {
  SecretModeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'secretModeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$secretModeHash();

  @$internal
  @override
  SecretMode create() => SecretMode();
}

String _$secretModeHash() => r'6ef160d4cf681a307a77984141efe7a8643c562a';

abstract class _$SecretMode extends $AsyncNotifier<bool> {
  FutureOr<bool> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<bool>, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<bool>, bool>,
              AsyncValue<bool>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
