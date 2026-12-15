// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'external_folder_remover_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// 解除の途中で破棄されないように保持する。

@ProviderFor(externalFolderRemover)
final externalFolderRemoverProvider = ExternalFolderRemoverProvider._();

/// 解除の途中で破棄されないように保持する。

final class ExternalFolderRemoverProvider
    extends
        $FunctionalProvider<
          ExternalFolderRemover,
          ExternalFolderRemover,
          ExternalFolderRemover
        >
    with $Provider<ExternalFolderRemover> {
  /// 解除の途中で破棄されないように保持する。
  ExternalFolderRemoverProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'externalFolderRemoverProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$externalFolderRemoverHash();

  @$internal
  @override
  $ProviderElement<ExternalFolderRemover> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ExternalFolderRemover create(Ref ref) {
    return externalFolderRemover(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ExternalFolderRemover value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ExternalFolderRemover>(value),
    );
  }
}

String _$externalFolderRemoverHash() =>
    r'f55bbd12d7d96ada963cbf1aca874346dfde6233';
