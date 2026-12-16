// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'call_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The call functions and calls/{callId}.

@ProviderFor(callSignaling)
final callSignalingProvider = CallSignalingProvider._();

/// The call functions and calls/{callId}.

final class CallSignalingProvider
    extends $FunctionalProvider<CallSignaling, CallSignaling, CallSignaling>
    with $Provider<CallSignaling> {
  /// The call functions and calls/{callId}.
  CallSignalingProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'callSignalingProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$callSignalingHash();

  @$internal
  @override
  $ProviderElement<CallSignaling> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  CallSignaling create(Ref ref) {
    return callSignaling(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(CallSignaling value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<CallSignaling>(value),
    );
  }
}

String _$callSignalingHash() => r'5c6a1e6bb259604c817e96635348db0bd99bd564';

/// A fresh media connection for each call.

@ProviderFor(callMediaFactory)
final callMediaFactoryProvider = CallMediaFactoryProvider._();

/// A fresh media connection for each call.

final class CallMediaFactoryProvider
    extends
        $FunctionalProvider<
          CallMedia Function(),
          CallMedia Function(),
          CallMedia Function()
        >
    with $Provider<CallMedia Function()> {
  /// A fresh media connection for each call.
  CallMediaFactoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'callMediaFactoryProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$callMediaFactoryHash();

  @$internal
  @override
  $ProviderElement<CallMedia Function()> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  CallMedia Function() create(Ref ref) {
    return callMediaFactory(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(CallMedia Function() value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<CallMedia Function()>(value),
    );
  }
}

String _$callMediaFactoryHash() => r'ec0acbfabcc2e641fd779a43910c25a53185f328';

@ProviderFor(callDevice)
final callDeviceProvider = CallDeviceProvider._();

final class CallDeviceProvider
    extends $FunctionalProvider<CallDevice, CallDevice, CallDevice>
    with $Provider<CallDevice> {
  CallDeviceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'callDeviceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$callDeviceHash();

  @$internal
  @override
  $ProviderElement<CallDevice> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  CallDevice create(Ref ref) {
    return callDevice(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(CallDevice value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<CallDevice>(value),
    );
  }
}

String _$callDeviceHash() => r'f284f879872caadb62fb201bc1c76f4302bded28';

/// Ringing and the ongoing-call notification outside the app.

@ProviderFor(callRinger)
final callRingerProvider = CallRingerProvider._();

/// Ringing and the ongoing-call notification outside the app.

final class CallRingerProvider
    extends $FunctionalProvider<CallRinger, CallRinger, CallRinger>
    with $Provider<CallRinger> {
  /// Ringing and the ongoing-call notification outside the app.
  CallRingerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'callRingerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$callRingerHash();

  @$internal
  @override
  $ProviderElement<CallRinger> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  CallRinger create(Ref ref) {
    return callRinger(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(CallRinger value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<CallRinger>(value),
    );
  }
}

String _$callRingerHash() => r'cc0b599dc983b5c7d0a6aef6d715ce4021ebcc5b';

/// The clock (tests move it).

@ProviderFor(callClock)
final callClockProvider = CallClockProvider._();

/// The clock (tests move it).

final class CallClockProvider
    extends
        $FunctionalProvider<
          DateTime Function(),
          DateTime Function(),
          DateTime Function()
        >
    with $Provider<DateTime Function()> {
  /// The clock (tests move it).
  CallClockProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'callClockProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$callClockHash();

  @$internal
  @override
  $ProviderElement<DateTime Function()> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  DateTime Function() create(Ref ref) {
    return callClock(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DateTime Function() value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DateTime Function()>(value),
    );
  }
}

String _$callClockHash() => r'1bd5a32f595221904e7d2e324b7f69f3d9e7a1e8';

/// The one call on this phone and everything it does. Screens only read
/// [CallState] and call these methods; every change of the call itself is
/// asked of the server, whose calls/{callId} doc has the last word.

@ProviderFor(CallController)
final callControllerProvider = CallControllerProvider._();

/// The one call on this phone and everything it does. Screens only read
/// [CallState] and call these methods; every change of the call itself is
/// asked of the server, whose calls/{callId} doc has the last word.
final class CallControllerProvider
    extends $NotifierProvider<CallController, CallState> {
  /// The one call on this phone and everything it does. Screens only read
  /// [CallState] and call these methods; every change of the call itself is
  /// asked of the server, whose calls/{callId} doc has the last word.
  CallControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'callControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$callControllerHash();

  @$internal
  @override
  CallController create() => CallController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(CallState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<CallState>(value),
    );
  }
}

String _$callControllerHash() => r'2bbfc112674033921a2fcf0028e7fa5ad51c6c3b';

/// The one call on this phone and everything it does. Screens only read
/// [CallState] and call these methods; every change of the call itself is
/// asked of the server, whose calls/{callId} doc has the last word.

abstract class _$CallController extends $Notifier<CallState> {
  CallState build();
  @$mustCallSuper
  @override
  void runBuild() {
    final ref = this.ref as $Ref<CallState, CallState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<CallState, CallState>,
              CallState,
              Object?,
              Object?
            >;
    element.handleCreate(ref, build);
  }
}
