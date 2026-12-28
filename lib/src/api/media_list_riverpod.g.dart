// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'media_list_riverpod.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(MediaListFilterNotifier)
final mediaListFilterProvider = MediaListFilterNotifierProvider._();

final class MediaListFilterNotifierProvider
    extends $NotifierProvider<MediaListFilterNotifier, MediaListFilter> {
  MediaListFilterNotifierProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'mediaListFilterProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$mediaListFilterNotifierHash();

  @$internal
  @override
  MediaListFilterNotifier create() => MediaListFilterNotifier();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(MediaListFilter value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<MediaListFilter>(value),
    );
  }
}

String _$mediaListFilterNotifierHash() =>
    r'9c64caa397e951b4c6d6952cc0611ea51c824775';

abstract class _$MediaListFilterNotifier extends $Notifier<MediaListFilter> {
  MediaListFilter build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<MediaListFilter, MediaListFilter>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<MediaListFilter, MediaListFilter>,
              MediaListFilter,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Cached unfiltered source of recordings. Decouples disk/Web I/O from
/// reactive in-memory filtering in [MediaListNotifier].

@ProviderFor(RawMediaListNotifier)
final rawMediaListProvider = RawMediaListNotifierProvider._();

/// Cached unfiltered source of recordings. Decouples disk/Web I/O from
/// reactive in-memory filtering in [MediaListNotifier].
final class RawMediaListNotifierProvider
    extends $AsyncNotifierProvider<RawMediaListNotifier, List<RecordingInfo>> {
  /// Cached unfiltered source of recordings. Decouples disk/Web I/O from
  /// reactive in-memory filtering in [MediaListNotifier].
  RawMediaListNotifierProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'rawMediaListProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$rawMediaListNotifierHash();

  @$internal
  @override
  RawMediaListNotifier create() => RawMediaListNotifier();
}

String _$rawMediaListNotifierHash() =>
    r'c6b960f7cf3f40e92db85a7036114e48b0b3df3b';

/// Cached unfiltered source of recordings. Decouples disk/Web I/O from
/// reactive in-memory filtering in [MediaListNotifier].

abstract class _$RawMediaListNotifier
    extends $AsyncNotifier<List<RecordingInfo>> {
  FutureOr<List<RecordingInfo>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<List<RecordingInfo>>, List<RecordingInfo>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<RecordingInfo>>, List<RecordingInfo>>,
              AsyncValue<List<RecordingInfo>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Distinct non-empty extractors present in [rawMediaListProvider], sorted
/// case-insensitively.

@ProviderFor(availableExtractors)
final availableExtractorsProvider = AvailableExtractorsProvider._();

/// Distinct non-empty extractors present in [rawMediaListProvider], sorted
/// case-insensitively.

final class AvailableExtractorsProvider
    extends $FunctionalProvider<List<String>, List<String>, List<String>>
    with $Provider<List<String>> {
  /// Distinct non-empty extractors present in [rawMediaListProvider], sorted
  /// case-insensitively.
  AvailableExtractorsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'availableExtractorsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$availableExtractorsHash();

  @$internal
  @override
  $ProviderElement<List<String>> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  List<String> create(Ref ref) {
    return availableExtractors(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$availableExtractorsHash() =>
    r'b5a440a4babf0c76274a3b482813d890c72c1b6c';

/// Pure in-memory filtered and sorted projection of [rawMediaListProvider].

@ProviderFor(MediaListNotifier)
final mediaListProvider = MediaListNotifierProvider._();

/// Pure in-memory filtered and sorted projection of [rawMediaListProvider].
final class MediaListNotifierProvider
    extends $AsyncNotifierProvider<MediaListNotifier, List<RecordingInfo>> {
  /// Pure in-memory filtered and sorted projection of [rawMediaListProvider].
  MediaListNotifierProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'mediaListProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$mediaListNotifierHash();

  @$internal
  @override
  MediaListNotifier create() => MediaListNotifier();
}

String _$mediaListNotifierHash() => r'f5e0bc80a84aaff1a137afee0b538625227d2110';

/// Pure in-memory filtered and sorted projection of [rawMediaListProvider].

abstract class _$MediaListNotifier extends $AsyncNotifier<List<RecordingInfo>> {
  FutureOr<List<RecordingInfo>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<List<RecordingInfo>>, List<RecordingInfo>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<RecordingInfo>>, List<RecordingInfo>>,
              AsyncValue<List<RecordingInfo>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(SearchPhraseNotifier)
final searchPhraseProvider = SearchPhraseNotifierProvider._();

final class SearchPhraseNotifierProvider
    extends $NotifierProvider<SearchPhraseNotifier, String> {
  SearchPhraseNotifierProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'searchPhraseProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$searchPhraseNotifierHash();

  @$internal
  @override
  SearchPhraseNotifier create() => SearchPhraseNotifier();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String>(value),
    );
  }
}

String _$searchPhraseNotifierHash() =>
    r'4f0aa95b06de981e363cc8e4b55420f6de581855';

abstract class _$SearchPhraseNotifier extends $Notifier<String> {
  String build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String, String>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String, String>,
              String,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
