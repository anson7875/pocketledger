import 'package:flutter/services.dart';

import '../domain/app_security.dart';

/// Pure on-device authentication and window privacy controls.
abstract interface class LocalAppSecurity {
  /// Returns `true` if device supports biometrics or system screen-lock credential.
  Future<bool> canAuthenticate();

  /// Prompt OS biometric / device credential dialog with localized [reason].
  Future<BiometricAuthOutcome> authenticate({required String reason});

  /// Toggle Android `FLAG_SECURE` screenshot / recents-thumbnail protection.
  Future<bool> setFlagSecure(bool enabled);
}

class MethodChannelLocalAppSecurity implements LocalAppSecurity {
  static const MethodChannel _channel =
      MethodChannel('pocketledger/app_security');

  @override
  Future<bool> canAuthenticate() async {
    try {
      final supported = await _channel.invokeMethod<bool>('canAuthenticate');
      return supported ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } on Object {
      return false;
    }
  }

  @override
  Future<BiometricAuthOutcome> authenticate({required String reason}) async {
    try {
      final outcome = await _channel.invokeMethod<String>('authenticate', {
        'reason': reason,
      });
      return switch (outcome) {
        'authenticated' => BiometricAuthOutcome.authenticated,
        'not_available' => BiometricAuthOutcome.notAvailable,
        _ => BiometricAuthOutcome.failedOrCancelled,
      };
    } on MissingPluginException {
      return BiometricAuthOutcome.notAvailable;
    } on PlatformException catch (exc) {
      if (exc.code == 'NOT_AVAILABLE') {
        return BiometricAuthOutcome.notAvailable;
      }
      return BiometricAuthOutcome.failedOrCancelled;
    } on Object {
      return BiometricAuthOutcome.notAvailable;
    }
  }

  @override
  Future<bool> setFlagSecure(bool enabled) async {
    try {
      final applied = await _channel.invokeMethod<bool>('setFlagSecure', {
        'enabled': enabled,
      });
      return applied ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } on Object {
      return false;
    }
  }
}
