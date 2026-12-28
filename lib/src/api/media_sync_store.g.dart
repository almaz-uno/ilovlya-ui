// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'media_sync_store.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(mediaSyncStore)
final mediaSyncStoreProvider = MediaSyncStoreProvider._();

final class MediaSyncStoreProvider
    extends $FunctionalProvider<MediaSyncStore, MediaSyncStore, MediaSyncStore>
    with $Provider<MediaSyncStore> {
  MediaSyncStoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'mediaSyncStoreProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$mediaSyncStoreHash();

  @$internal
  @override
  $ProviderElement<MediaSyncStore> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  MediaSyncStore create(Ref ref) {
    return mediaSyncStore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(MediaSyncStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<MediaSyncStore>(value),
    );
  }
}

String _$mediaSyncStoreHash() => r'dba5142cffe0b86c7f18150d68ec35c976881123';
