// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'business_access_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// What the signed-in user may do in [businessId].
///
/// Synchronous on purpose: until the business and team have loaded it is
/// [BusinessAccess.none] (no permissions), never a loading state, so screens
/// don't flicker and nobody briefly gets buttons they shouldn't have.
/// Rebuilds when the business, the team or the user change, and on its own
/// the moment an extra permission expires.

@ProviderFor(businessAccess)
final businessAccessProvider = BusinessAccessFamily._();

/// What the signed-in user may do in [businessId].
///
/// Synchronous on purpose: until the business and team have loaded it is
/// [BusinessAccess.none] (no permissions), never a loading state, so screens
/// don't flicker and nobody briefly gets buttons they shouldn't have.
/// Rebuilds when the business, the team or the user change, and on its own
/// the moment an extra permission expires.

final class BusinessAccessProvider
    extends $FunctionalProvider<BusinessAccess, BusinessAccess, BusinessAccess>
    with $Provider<BusinessAccess> {
  /// What the signed-in user may do in [businessId].
  ///
  /// Synchronous on purpose: until the business and team have loaded it is
  /// [BusinessAccess.none] (no permissions), never a loading state, so screens
  /// don't flicker and nobody briefly gets buttons they shouldn't have.
  /// Rebuilds when the business, the team or the user change, and on its own
  /// the moment an extra permission expires.
  BusinessAccessProvider._({
    required BusinessAccessFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'businessAccessProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$businessAccessHash();

  @override
  String toString() {
    return r'businessAccessProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<BusinessAccess> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  BusinessAccess create(Ref ref) {
    final argument = this.argument as String;
    return businessAccess(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(BusinessAccess value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<BusinessAccess>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is BusinessAccessProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$businessAccessHash() => r'f0945e1dee002fa30f61b843f4eb921e0c27d704';

/// What the signed-in user may do in [businessId].
///
/// Synchronous on purpose: until the business and team have loaded it is
/// [BusinessAccess.none] (no permissions), never a loading state, so screens
/// don't flicker and nobody briefly gets buttons they shouldn't have.
/// Rebuilds when the business, the team or the user change, and on its own
/// the moment an extra permission expires.

final class BusinessAccessFamily extends $Family
    with $FunctionalFamilyOverride<BusinessAccess, String> {
  BusinessAccessFamily._()
    : super(
        retry: null,
        name: r'businessAccessProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// What the signed-in user may do in [businessId].
  ///
  /// Synchronous on purpose: until the business and team have loaded it is
  /// [BusinessAccess.none] (no permissions), never a loading state, so screens
  /// don't flicker and nobody briefly gets buttons they shouldn't have.
  /// Rebuilds when the business, the team or the user change, and on its own
  /// the moment an extra permission expires.

  BusinessAccessProvider call(String businessId) =>
      BusinessAccessProvider._(argument: businessId, from: this);

  @override
  String toString() => r'businessAccessProvider';
}
