// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'savings_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The planned payments of one Savings Planner event.
///
/// Cache first, then kept live from the cloud. Every change is saved on the
/// phone straight away, uploaded by the event sync, and its reminder is
/// scheduled or cancelled at once.

@ProviderFor(SavingsEntries)
final savingsEntriesProvider = SavingsEntriesFamily._();

/// The planned payments of one Savings Planner event.
///
/// Cache first, then kept live from the cloud. Every change is saved on the
/// phone straight away, uploaded by the event sync, and its reminder is
/// scheduled or cancelled at once.
final class SavingsEntriesProvider
    extends $AsyncNotifierProvider<SavingsEntries, List<SavingsEntryModel>> {
  /// The planned payments of one Savings Planner event.
  ///
  /// Cache first, then kept live from the cloud. Every change is saved on the
  /// phone straight away, uploaded by the event sync, and its reminder is
  /// scheduled or cancelled at once.
  SavingsEntriesProvider._({
    required SavingsEntriesFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'savingsEntriesProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$savingsEntriesHash();

  @override
  String toString() {
    return r'savingsEntriesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  SavingsEntries create() => SavingsEntries();

  @override
  bool operator ==(Object other) {
    return other is SavingsEntriesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$savingsEntriesHash() => r'02895bed4a22bb2262cdc168ff89b874f52315f5';

/// The planned payments of one Savings Planner event.
///
/// Cache first, then kept live from the cloud. Every change is saved on the
/// phone straight away, uploaded by the event sync, and its reminder is
/// scheduled or cancelled at once.

final class SavingsEntriesFamily extends $Family
    with
        $ClassFamilyOverride<
          SavingsEntries,
          AsyncValue<List<SavingsEntryModel>>,
          List<SavingsEntryModel>,
          FutureOr<List<SavingsEntryModel>>,
          String
        > {
  SavingsEntriesFamily._()
    : super(
        retry: null,
        name: r'savingsEntriesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// The planned payments of one Savings Planner event.
  ///
  /// Cache first, then kept live from the cloud. Every change is saved on the
  /// phone straight away, uploaded by the event sync, and its reminder is
  /// scheduled or cancelled at once.

  SavingsEntriesProvider call(String eventId) =>
      SavingsEntriesProvider._(argument: eventId, from: this);

  @override
  String toString() => r'savingsEntriesProvider';
}

/// The planned payments of one Savings Planner event.
///
/// Cache first, then kept live from the cloud. Every change is saved on the
/// phone straight away, uploaded by the event sync, and its reminder is
/// scheduled or cancelled at once.

abstract class _$SavingsEntries
    extends $AsyncNotifier<List<SavingsEntryModel>> {
  late final _$args = ref.$arg as String;
  String get eventId => _$args;

  FutureOr<List<SavingsEntryModel>> build(String eventId);
  @$mustCallSuper
  @override
  void runBuild() {
    final ref =
        this.ref
            as $Ref<
              AsyncValue<List<SavingsEntryModel>>,
              List<SavingsEntryModel>
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<List<SavingsEntryModel>>,
                List<SavingsEntryModel>
              >,
              AsyncValue<List<SavingsEntryModel>>,
              Object?,
              Object?
            >;
    element.handleCreate(ref, () => build(_$args));
  }
}
