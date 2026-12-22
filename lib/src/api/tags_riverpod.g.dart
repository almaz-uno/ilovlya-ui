// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'tags_riverpod.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(tagsApiClient)
final tagsApiClientProvider = TagsApiClientProvider._();

final class TagsApiClientProvider
    extends $FunctionalProvider<TagsApiClient, TagsApiClient, TagsApiClient>
    with $Provider<TagsApiClient> {
  TagsApiClientProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tagsApiClientProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tagsApiClientHash();

  @$internal
  @override
  $ProviderElement<TagsApiClient> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TagsApiClient create(Ref ref) {
    return tagsApiClient(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TagsApiClient value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TagsApiClient>(value),
    );
  }
}

String _$tagsApiClientHash() => r'2cfefe53822bd23973aa2ac29da4ff137a0f8445';

@ProviderFor(TagsNotifier)
final tagsProvider = TagsNotifierProvider._();

final class TagsNotifierProvider
    extends $AsyncNotifierProvider<TagsNotifier, TagsState> {
  TagsNotifierProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tagsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tagsNotifierHash();

  @$internal
  @override
  TagsNotifier create() => TagsNotifier();
}

String _$tagsNotifierHash() => r'eac6c332e1b25c6c98b6a695c0c7cb17017fc33d';

abstract class _$TagsNotifier extends $AsyncNotifier<TagsState> {
  FutureOr<TagsState> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<TagsState>, TagsState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<TagsState>, TagsState>,
              AsyncValue<TagsState>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
