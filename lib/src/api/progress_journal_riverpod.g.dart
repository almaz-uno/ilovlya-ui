// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'progress_journal_riverpod.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ProgressJournalNotifier)
final progressJournalProvider = ProgressJournalNotifierProvider._();

final class ProgressJournalNotifierProvider
    extends $NotifierProvider<ProgressJournalNotifier, ProgressJournalState> {
  ProgressJournalNotifierProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'progressJournalProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$progressJournalNotifierHash();

  @$internal
  @override
  ProgressJournalNotifier create() => ProgressJournalNotifier();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ProgressJournalState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ProgressJournalState>(value),
    );
  }
}

String _$progressJournalNotifierHash() =>
    r'b1e601a2de9bd9f7253c6066a870a10a99a85cae';

abstract class _$ProgressJournalNotifier
    extends $Notifier<ProgressJournalState> {
  ProgressJournalState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ProgressJournalState, ProgressJournalState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ProgressJournalState, ProgressJournalState>,
              ProgressJournalState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
