import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import '../database/database_helper.dart';

/// Manages tactile haptic feedback and native UI sound effects across the app.
class FeedbackService {
  static final FeedbackService instance = FeedbackService();

  static const String keySoundEnabled = 'sound_effects_enabled';
  static const String keyHapticEnabled = 'haptic_feedback_enabled';
  static const MethodChannel _channel = MethodChannel('com.morningcafe.morning_cafe/feedback');

  final DatabaseHelper _dbHelper;
  bool _initialized = false;
  bool _soundEnabled = true;
  bool _hapticEnabled = true;

  FeedbackService([DatabaseHelper? dbHelper]) : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  bool get soundEnabledSync => _soundEnabled;
  bool get hapticEnabledSync => _hapticEnabled;

  /// Loads cached feedback preferences from SQLite app_settings.
  Future<void> init() async {
    try {
      final db = await _dbHelper.database;
      final rows = await db.query(
        'app_settings',
        where: 'key IN (?, ?)',
        whereArgs: [keySoundEnabled, keyHapticEnabled],
      );
      bool sound = true;
      bool haptic = true;
      for (final row in rows) {
        if (row['key'] == keySoundEnabled) {
          sound = row['value'] != 'false';
        } else if (row['key'] == keyHapticEnabled) {
          haptic = row['value'] != 'false';
        }
      }
      _soundEnabled = sound;
      _hapticEnabled = haptic;
    } catch (_) {
      // Keep safe defaults if DB is unavailable.
    } finally {
      _initialized = true;
    }
  }

  Future<void> _ensureInitialized() async {
    if (!_initialized) {
      await init();
    }
  }

  Future<bool> isSoundEnabled() async {
    await _ensureInitialized();
    return _soundEnabled;
  }

  Future<void> setSoundEnabled(bool enabled) async {
    _soundEnabled = enabled;
    _initialized = true;
    final db = await _dbHelper.database;
    await db.insert(
      'app_settings',
      {'key': keySoundEnabled, 'value': enabled ? 'true' : 'false'},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<bool> isHapticEnabled() async {
    await _ensureInitialized();
    return _hapticEnabled;
  }

  Future<void> setHapticEnabled(bool enabled) async {
    _hapticEnabled = enabled;
    _initialized = true;
    final db = await _dbHelper.database;
    await db.insert(
      'app_settings',
      {'key': keyHapticEnabled, 'value': enabled ? 'true' : 'false'},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _playSound(String soundKey, {double volume = 0.85}) async {
    await _ensureInitialized();
    if (!_soundEnabled) return;
    try {
      await _channel.invokeMethod<bool>('playSound', {
        'sound': soundKey,
        'volume': volume,
      });
    } catch (_) {
      // Ignore on unsupported platforms or headless tests.
    }
  }

  Future<void> _triggerHaptic(String pattern, Future<void> Function() fallback) async {
    await _ensureInitialized();
    if (!_hapticEnabled) return;
    try {
      final handled = await _channel.invokeMethod<bool>('triggerHaptic', {
        'pattern': pattern,
      });
      if (handled == true) return;
    } catch (_) {
      // Fall back to Flutter's built-in HapticFeedback below.
    }
    try {
      await fallback();
    } catch (_) {
      // Ignore in non-widget headless unit tests.
    }
  }

  /// Celebratory chime and double-pulse haptic when daily sales are saved or updated.
  Future<void> saleSuccess() async {
    await Future.wait([
      _playSound('sale_success', volume: 0.90),
      _triggerHaptic('double_pulse', HapticFeedback.heavyImpact),
    ]);
  }

  /// Warm crystal unlock chime and crisp double-pulse haptic on PIN or fingerprint unlock.
  Future<void> loginSuccess() async {
    await Future.wait([
      _playSound('login_success', volume: 1.0),
      _triggerHaptic('double_pulse', HapticFeedback.mediumImpact),
    ]);
  }

  /// Rising pop chime and stock haptic when purchases, opening stock, or stock counts are saved.
  Future<void> stockAdded() async {
    await Future.wait([
      _playSound('stock_added', volume: 0.88),
      _triggerHaptic('stock', HapticFeedback.mediumImpact),
    ]);
  }

  /// Clean soft confirmation chime and click haptic for general saves (recipes, finance, settings, backup).
  Future<void> actionSuccess() async {
    await Future.wait([
      _playSound('action_success', volume: 0.78),
      _triggerHaptic('confirm', HapticFeedback.lightImpact),
    ]);
  }

  /// Distinct alert tone and warning pulse for errors, wrong PIN, or low-stock alerts.
  Future<void> warningAlert() async {
    await Future.wait([
      _playSound('alert_warning', volume: 0.80),
      _triggerHaptic('warning', HapticFeedback.vibrate),
    ]);
  }

  /// Alias for [warningAlert] used on validation failures or rejected PINs.
  Future<void> errorAlert() => warningAlert();

  /// Tactile tap feedback for PIN keypad digits and primary steppers.
  Future<void> keyTap({bool withSound = false}) async {
    await Future.wait([
      if (withSound) _playSound('key_tap', volume: 0.42),
      _triggerHaptic('tap', HapticFeedback.selectionClick),
    ]);
  }

  /// Crisp silent haptic tick for navigation tabs and +/- quantity steppers.
  Future<void> selectionClick() async {
    await _triggerHaptic('tap', HapticFeedback.selectionClick);
  }
}
