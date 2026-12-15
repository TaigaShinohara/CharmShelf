// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'media_filter_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(MediaFilterNotifier)
final mediaFilterNotifierProvider = MediaFilterNotifierProvider._();

final class MediaFilterNotifierProvider
    extends $NotifierProvider<MediaFilterNotifier, MediaFilter> {
  MediaFilterNotifierProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'mediaFilterNotifierProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$mediaFilterNotifierHash();

  @$internal
  @override
  MediaFilterNotifier create() => MediaFilterNotifier();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(MediaFilter value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<MediaFilter>(value),
    );
  }
}

String _$mediaFilterNotifierHash() =>
    r'528df7ea6ebb8c99e7055345ae0198e020b0f7ef';

abstract class _$MediaFilterNotifier extends $Notifier<MediaFilter> {
  MediaFilter build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<MediaFilter, MediaFilter>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<MediaFilter, MediaFilter>,
              MediaFilter,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
