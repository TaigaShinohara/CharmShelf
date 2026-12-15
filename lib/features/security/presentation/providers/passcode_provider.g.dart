// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'passcode_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(PasscodeNotifier)
final passcodeNotifierProvider = PasscodeNotifierFamily._();

final class PasscodeNotifierProvider
    extends $NotifierProvider<PasscodeNotifier, PasscodeState> {
  PasscodeNotifierProvider._({
    required PasscodeNotifierFamily super.from,
    required (PasscodeMode, {Object? screen}) super.argument,
  }) : super(
         retry: null,
         name: r'passcodeNotifierProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$passcodeNotifierHash();

  @override
  String toString() {
    return r'passcodeNotifierProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  PasscodeNotifier create() => PasscodeNotifier();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PasscodeState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PasscodeState>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is PasscodeNotifierProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$passcodeNotifierHash() => r'e4d56d50d562fda52ae334d98cd1ddbde8e6a404';

final class PasscodeNotifierFamily extends $Family
    with
        $ClassFamilyOverride<
          PasscodeNotifier,
          PasscodeState,
          PasscodeState,
          PasscodeState,
          (PasscodeMode, {Object? screen})
        > {
  PasscodeNotifierFamily._()
    : super(
        retry: null,
        name: r'passcodeNotifierProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  PasscodeNotifierProvider call(PasscodeMode mode, {Object? screen}) =>
      PasscodeNotifierProvider._(argument: (mode, screen: screen), from: this);

  @override
  String toString() => r'passcodeNotifierProvider';
}

abstract class _$PasscodeNotifier extends $Notifier<PasscodeState> {
  late final _$args = ref.$arg as (PasscodeMode, {Object? screen});
  PasscodeMode get mode => _$args.$1;
  Object? get screen => _$args.screen;

  PasscodeState build(PasscodeMode mode, {Object? screen});
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<PasscodeState, PasscodeState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<PasscodeState, PasscodeState>,
              PasscodeState,
              Object?,
              Object?
            >;
    return element.handleCreate(
      ref,
      () => build(_$args.$1, screen: _$args.screen),
    );
  }
}
