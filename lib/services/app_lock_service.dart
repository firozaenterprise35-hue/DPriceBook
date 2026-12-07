import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

/// PIN + biometric app lock (Phase 2).
///
/// - The PIN (4 digits) lives ONLY in FlutterSecureStorage (encrypted
///   on-device storage). It is NEVER sent to Supabase, never written
///   to plain text, and never logged. There is no "show PIN" anywhere.
/// - Biometric (fingerprint / face) is optional and only a shortcut:
///   the PIN always works, and the app still opens when biometrics
///   are unavailable or fail — the user just types the PIN.
/// - Lock triggers: app start (when a PIN is set) and after 5 minutes
///   in the background (checked by Home via [shouldLock]).
/// - Forgot PIN: owner only — sign out and sign in again with the
///   Supabase password, then set a new PIN in Settings. There is no
///   backdoor: without the Supabase password the data stays locked.
///   (A retailer who forgets the PIN asks the owner to clear it —
///   the owner clears it from their own device in Settings.)
class AppLockService {
  static const _pinKey = 'pricebook_pin';
  static const _bioKey = 'pricebook_biometric_enabled';
  static const lockAfter = Duration(minutes: 5);

  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  final LocalAuthentication _auth = LocalAuthentication();

  DateTime? _lockedAt;

  /// Is a PIN set on this device?
  Future<bool> get isPinSet async =>
      (await _storage.read(key: _pinKey)) != null;

  /// Is biometric unlock turned on (and a PIN is set)?
  Future<bool> get isBiometricEnabled async {
    if (!await isPinSet) return false;
    return (await _storage.read(key: _bioKey)) == '1';
  }

  /// Can this device do biometrics at all?
  Future<bool> get canUseBiometrics async {
    try {
      return await _auth.canCheckBiometrics &&
          (await _auth.getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Set or change the PIN. Throws ArgumentError when invalid.
  Future<void> setPin(String pin) async {
    if (pin.length != 4 || int.tryParse(pin) == null) {
      throw ArgumentError('PIN 4 সংখ্যার হতে হবে');
    }
    await _storage.write(key: _pinKey, value: pin);
  }

  /// Remove the PIN (also turns biometric off). Owner only — the
  /// Settings screen enforces the role; this service enforces nothing.
  Future<void> clearPin() async {
    await _storage.delete(key: _pinKey);
    await _storage.delete(key: _bioKey);
  }

  Future<void> setBiometricEnabled(bool enabled) async {
    if (enabled && !await isPinSet) {
      throw ArgumentError('আগে PIN সেট করুন, তারপর বায়োমেট্রিক চালু হবে');
    }
    await _storage.write(key: _bioKey, value: enabled ? '1' : '0');
  }

  /// Check a typed PIN (constant-time enough for a 4-digit local PIN).
  Future<bool> checkPin(String pin) async {
    final saved = await _storage.read(key: _pinKey);
    if (saved == null) return true; // no PIN set → open
    return saved == pin;
  }

  /// Try biometric unlock. Returns false when unavailable / failed /
  /// cancelled — the caller then falls back to the PIN field.
  Future<bool> tryBiometric() async {
    try {
      if (!await isBiometricEnabled) return false;
      return await _auth.authenticate(
        localizedReason: 'Firoza PriceBook খুলতে আঙুলের ছাপ / Face ID দিন',
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Mark the moment the app went to background.
  void markBackgrounded() {
    _lockedAt = DateTime.now();
  }

  /// Should the lock screen show now? True when a PIN is set and the
  /// app was in the background for 5+ minutes (or never unlocked yet).
  Future<bool> shouldLock() async {
    if (!await isPinSet) return false;
    if (_lockedAt == null) return true; // fresh start, PIN set
    return DateTime.now().difference(_lockedAt!) >= lockAfter;
  }

  /// Called after a successful unlock.
  void markUnlocked() {
    _lockedAt = null;
  }
}
