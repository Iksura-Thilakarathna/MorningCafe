import 'dart:convert';
import 'dart:math';
import 'package:local_auth/local_auth.dart';
import 'package:sqflite/sqflite.dart';
import '../database/database_helper.dart';

class AuthStatus {
  final bool hasPin;
  final bool biometricEnabled;
  final bool autoLockOnBackground;

  const AuthStatus({
    required this.hasPin,
    required this.biometricEnabled,
    required this.autoLockOnBackground,
  });

  bool get isLockEnabled => hasPin || biometricEnabled;
}

class AuthService {
  /// Temporarily prevents background auto-lock while system file/share sheets are open.
  static bool suppressAutoLock = false;

  static const String keyBiometricEnabled = 'biometric_enabled';
  static const String keyPinHash = 'app_pin_hash';
  static const String keyPinSalt = 'app_pin_salt';
  static const String keyAutoLockBackground = 'auto_lock_on_background';

  final DatabaseHelper _dbHelper;
  final LocalAuthentication _localAuth;

  AuthService([DatabaseHelper? dbHelper, LocalAuthentication? localAuth])
      : _dbHelper = dbHelper ?? DatabaseHelper.instance,
        _localAuth = localAuth ?? LocalAuthentication();

  Future<String?> _getSetting(Database db, String key) async {
    final res = await db.query('app_settings', where: 'key = ?', whereArgs: [key], limit: 1);
    if (res.isEmpty) return null;
    return res.first['value'] as String?;
  }

  Future<void> _setSetting(Database db, String key, String value) async {
    await db.insert(
      'app_settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<AuthStatus> getAuthStatus() async {
    final db = await _dbHelper.database;
    final bioVal = await _getSetting(db, keyBiometricEnabled);
    final pinHash = await _getSetting(db, keyPinHash);
    final autoBgVal = await _getSetting(db, keyAutoLockBackground);

    return AuthStatus(
      hasPin: pinHash != null && pinHash.isNotEmpty,
      biometricEnabled: bioVal == 'true',
      autoLockOnBackground: autoBgVal != 'false',
    );
  }

  Future<bool> hasPin() async {
    final status = await getAuthStatus();
    return status.hasPin;
  }

  Future<bool> isLockEnabled() async {
    final status = await getAuthStatus();
    return status.isLockEnabled;
  }

  Future<void> setPin(String pin) async {
    final clean = pin.trim();
    if (!RegExp(r'^\d{4}$').hasMatch(clean)) {
      throw ArgumentError('PIN must be exactly 4 digits');
    }

    final salt = _generateSalt();
    final hash = _hashPin(clean, salt);
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      await txn.insert(
        'app_settings',
        {'key': keyPinSalt, 'value': salt},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert(
        'app_settings',
        {'key': keyPinHash, 'value': hash},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  Future<bool> verifyPin(String pin) async {
    final clean = pin.trim();
    if (!RegExp(r'^\d{4}$').hasMatch(clean)) return false;

    final db = await _dbHelper.database;
    final salt = await _getSetting(db, keyPinSalt);
    final expectedHash = await _getSetting(db, keyPinHash);
    if (salt == null || salt.isEmpty || expectedHash == null || expectedHash.isEmpty) {
      return false;
    }

    final actualHash = _hashPin(clean, salt);
    return _constantTimeEquals(actualHash, expectedHash);
  }

  Future<void> removePin() async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      await txn.delete('app_settings', where: 'key IN (?, ?)', whereArgs: [keyPinHash, keyPinSalt]);
    });
  }

  Future<void> setBiometricEnabled(bool enabled) async {
    final db = await _dbHelper.database;
    await _setSetting(db, keyBiometricEnabled, enabled ? 'true' : 'false');
  }

  Future<void> setAutoLockOnBackground(bool enabled) async {
    final db = await _dbHelper.database;
    await _setSetting(db, keyAutoLockBackground, enabled ? 'true' : 'false');
  }

  Future<bool> isBiometricHardwareSupported() async {
    try {
      final canCheck = await _localAuth.canCheckBiometrics;
      final supported = await _localAuth.isDeviceSupported();
      return canCheck || supported;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticateWithBiometrics({
    String reason = 'Unlock Morning Cafe Business Manager',
  }) async {
    try {
      return await _localAuth.authenticate(localizedReason: reason);
    } catch (_) {
      return false;
    }
  }

  String _generateSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes);
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// Pure-Dart SHA-256 digest over `salt:pin` so PINs are never stored in plaintext.
  String _hashPin(String pin, String salt) {
    final input = utf8.encode('$salt:$pin:morning_cafe_v1');
    return _sha256Hex(input);
  }

  static String _sha256Hex(List<int> data) {
    const k = <int>[
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
      0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
      0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
      0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
      0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ];

    int h0 = 0x6a09e667;
    int h1 = 0xbb67ae85;
    int h2 = 0x3c6ef372;
    int h3 = 0xa54ff53a;
    int h4 = 0x510e527f;
    int h5 = 0x9b05688c;
    int h6 = 0x1f83d9ab;
    int h7 = 0x5be0cd19;

    int rotr(int x, int n) => ((x & 0xffffffff) >>> n) | ((x << (32 - n)) & 0xffffffff);

    final bitLen = data.length * 8;
    final padded = <int>[...data, 0x80];
    while ((padded.length % 64) != 56) {
      padded.add(0);
    }
    for (int shift = 56; shift >= 0; shift -= 8) {
      padded.add((bitLen >> shift) & 0xff);
    }

    final w = List<int>.filled(64, 0);
    for (int offset = 0; offset < padded.length; offset += 64) {
      for (int i = 0; i < 16; i++) {
        final j = offset + i * 4;
        w[i] = ((padded[j] << 24) | (padded[j + 1] << 16) | (padded[j + 2] << 8) | padded[j + 3]) & 0xffffffff;
      }
      for (int i = 16; i < 64; i++) {
        final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ ((w[i - 15] & 0xffffffff) >>> 3);
        final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ ((w[i - 2] & 0xffffffff) >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }

      int a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
      for (int i = 0; i < 64; i++) {
        final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        final ch = (e & f) ^ ((~e) & g);
        final temp1 = (h + s1 + ch + k[i] + w[i]) & 0xffffffff;
        final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (s0 + maj) & 0xffffffff;

        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xffffffff;
      }

      h0 = (h0 + a) & 0xffffffff;
      h1 = (h1 + b) & 0xffffffff;
      h2 = (h2 + c) & 0xffffffff;
      h3 = (h3 + d) & 0xffffffff;
      h4 = (h4 + e) & 0xffffffff;
      h5 = (h5 + f) & 0xffffffff;
      h6 = (h6 + g) & 0xffffffff;
      h7 = (h7 + h) & 0xffffffff;
    }

    return [h0, h1, h2, h3, h4, h5, h6, h7]
        .map((v) => v.toRadixString(16).padLeft(8, '0'))
        .join();
  }
}
