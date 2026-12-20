import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/database/database_helper.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/services/low_stock_alert_service.dart';
import '../../../core/theme/app_theme.dart';

class SettingsScreen extends StatefulWidget {
  final ThemeMode currentThemeMode;
  final Function(ThemeMode) onThemeModeChanged;
  final VoidCallback? onSecuritySettingsChanged;
  final VoidCallback? onLockAppRequested;

  const SettingsScreen({
    super.key,
    required this.currentThemeMode,
    required this.onThemeModeChanged,
    this.onSecuritySettingsChanged,
    this.onLockAppRequested,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final AuthService _authService = AuthService();
  AuthStatus _authStatus = const AuthStatus(
    hasPin: false,
    biometricEnabled: false,
    autoLockOnBackground: true,
  );
  bool _lowStockAlertsEnabled = true;
  bool _soundEnabled = true;
  bool _hapticEnabled = true;
  Map<String, int> _dbStats = {};

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final db = await DatabaseHelper.instance.database;
    final authStatus = await _authService.getAuthStatus();
    final lowStockEnabled = await LowStockAlertService.instance.isAlertsEnabled();
    final soundEnabled = await FeedbackService.instance.isSoundEnabled();
    final hapticEnabled = await FeedbackService.instance.isHapticEnabled();

    final prodCount = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM products')) ?? 0;
    final ingCount = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM ingredients')) ?? 0;
    final saleCount = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM daily_sales')) ?? 0;
    final purCount = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM purchases')) ?? 0;

    if (mounted) {
      setState(() {
        _authStatus = authStatus;
        _lowStockAlertsEnabled = lowStockEnabled;
        _soundEnabled = soundEnabled;
        _hapticEnabled = hapticEnabled;
        _dbStats = {
          'Products': prodCount,
          'Ingredients': ingCount,
          'Daily Sales': saleCount,
          'Purchases': purCount,
        };
      });
    }
  }

  Future<String?> _promptPinInput({
    required String title,
    required String hint,
  }) async {
    final ctrl = TextEditingController();
    String? errMsg;

    final result = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return StatefulBuilder(
          builder: (dlgCtx, setDlgState) {
            return AlertDialog(
              title: Text(title),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    obscureText: true,
                    maxLength: 4,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: hint,
                      counterText: '',
                      errorText: errMsg,
                    ),
                  ),
                ],
              ),
              actions: [
                OutlinedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                    side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
                  ),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
                    foregroundColor: isDark ? const Color(0xFF160E0A) : Colors.white,
                  ),
                  onPressed: () {
                    final val = ctrl.text.trim();
                    if (!RegExp(r'^\d{4}$').hasMatch(val)) {
                      setDlgState(() => errMsg = 'Enter exactly 4 digits');
                      return;
                    }
                    Navigator.pop(ctx, val);
                  },
                  child: const Text('Continue', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );
    return result;
  }

  Future<void> _setupOrChangePin() async {
    if (_authStatus.hasPin) {
      final current = await _promptPinInput(
        title: 'Verify Current PIN',
        hint: 'Enter current 4-digit PIN',
      );
      if (current == null || !mounted) return;
      final ok = await _authService.verifyPin(current);
      if (!ok) {
        FeedbackService.instance.errorAlert();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Incorrect current PIN.'), backgroundColor: AppColors.danger),
          );
        }
        return;
      }
    }

    if (!mounted) return;
    final firstPin = await _promptPinInput(
      title: _authStatus.hasPin ? 'New App PIN' : 'Set 4-Digit App PIN',
      hint: 'Enter 4-digit PIN',
    );
    if (firstPin == null || !mounted) return;

    final confirmPin = await _promptPinInput(
      title: 'Confirm App PIN',
      hint: 'Re-enter 4-digit PIN',
    );
    if (confirmPin == null || !mounted) return;

    if (firstPin != confirmPin) {
      FeedbackService.instance.errorAlert();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PINs did not match. Please try again.'), backgroundColor: AppColors.danger),
      );
      return;
    }

    await _authService.setPin(firstPin);
    await _loadSettings();
    widget.onSecuritySettingsChanged?.call();
    FeedbackService.instance.actionSuccess();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('4-digit App PIN saved successfully!'), backgroundColor: AppColors.success),
      );
    }
  }

  Future<void> _removePin() async {
    final current = await _promptPinInput(
      title: 'Confirm PIN to Remove',
      hint: 'Enter current 4-digit PIN',
    );
    if (current == null || !mounted) return;
    final ok = await _authService.verifyPin(current);
    if (!ok) {
      FeedbackService.instance.errorAlert();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Incorrect PIN.'), backgroundColor: AppColors.danger),
        );
      }
      return;
    }

    await _authService.removePin();
    await _loadSettings();
    widget.onSecuritySettingsChanged?.call();
    FeedbackService.instance.actionSuccess();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('App PIN lock removed.')),
      );
    }
  }

  Future<void> _toggleBiometric(bool enabled) async {
    if (enabled) {
      final supported = await _authService.isBiometricHardwareSupported();
      if (!supported) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Fingerprint/biometrics unavailable on this device. Use 4-Digit App PIN instead.'),
            ),
          );
        }
        return;
      }
      final authenticated = await _authService.authenticateWithBiometrics(
        reason: 'Authenticate with fingerprint to enable app lock',
      );
      if (!authenticated) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Fingerprint verification cancelled.')),
          );
        }
        return;
      }
    }

    await _authService.setBiometricEnabled(enabled);
    await _loadSettings();
    widget.onSecuritySettingsChanged?.call();
    if (enabled) {
      FeedbackService.instance.actionSuccess();
    }
  }

  Future<void> _toggleAutoLock(bool enabled) async {
    await _authService.setAutoLockOnBackground(enabled);
    await _loadSettings();
    widget.onSecuritySettingsChanged?.call();
  }

  Future<void> _toggleSoundEffects(bool enabled) async {
    await FeedbackService.instance.setSoundEnabled(enabled);
    await _loadSettings();
    if (enabled) {
      FeedbackService.instance.actionSuccess();
    }
  }

  Future<void> _toggleHapticFeedback(bool enabled) async {
    await FeedbackService.instance.setHapticEnabled(enabled);
    await _loadSettings();
    if (enabled) {
      FeedbackService.instance.selectionClick();
    }
  }

  Future<void> _toggleLowStockAlerts(bool enabled) async {
    if (enabled) {
      await LowStockAlertService.instance.requestPermission();
    }
    await LowStockAlertService.instance.setAlertsEnabled(enabled);
    await _loadSettings();
  }

  Future<void> _checkLowStockNow() async {
    await LowStockAlertService.instance.requestPermission();
    if (!mounted) return;
    final items = await LowStockAlertService.instance.notifyIfLowStock(
      context: context,
      bypassSetting: true,
      forcePopup: true,
    );
    if (items.isEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All ingredient stock levels are currently above their minimum threshold.'),
          backgroundColor: AppColors.success,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Application Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Business Profile
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 4),
                      ],
                    ),
                    padding: const EdgeInsets.all(3),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(11),
                      child: Image.asset(
                        'assets/images/logo.png',
                        width: 58,
                        height: 58,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Morning Cafe Profile',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: isDark ? AppColors.highlightYellow : AppColors.primary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Location: ${AppConstants.businessLocation}',
                          style: TextStyle(fontSize: 12, color: isDark ? AppColors.textDark : AppColors.darkText),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Currency: ${AppConstants.defaultCurrency}',
                          style: TextStyle(fontSize: 12, color: isDark ? AppColors.textDark : AppColors.darkText),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Timezone: ${AppConstants.defaultTimezone}',
                          style: TextStyle(fontSize: 12, color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Appearance & Security
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.dark_mode_outlined, color: isDark ? AppColors.highlightYellow : AppColors.primary),
                  title: Text(
                    'Theme Mode',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  subtitle: Text(
                    widget.currentThemeMode.name.toUpperCase(),
                    style: TextStyle(color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
                  ),
                  trailing: DropdownButton<ThemeMode>(
                    value: widget.currentThemeMode,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: ThemeMode.system, child: Text('System')),
                      DropdownMenuItem(value: ThemeMode.light, child: Text('Light')),
                      DropdownMenuItem(value: ThemeMode.dark, child: Text('Dark')),
                    ],
                    onChanged: (mode) {
                      if (mode != null) widget.onThemeModeChanged(mode);
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.pin_outlined, color: isDark ? AppColors.highlightYellow : AppColors.primary),
                  title: Text(
                    '4-Digit App PIN',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  subtitle: Text(
                    _authStatus.hasPin ? 'PIN protection active' : 'Unlock app with a 4-digit PIN on any phone',
                    style: TextStyle(color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
                  ),
                  trailing: _authStatus.hasPin
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              onPressed: _setupOrChangePin,
                              child: Text(
                                'Change',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? AppColors.highlightYellow : AppColors.primary,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _removePin,
                              child: Text(
                                'Remove',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? AppColors.highlightRed : AppColors.danger,
                                ),
                              ),
                            ),
                          ],
                        )
                      : OutlinedButton(
                          onPressed: _setupOrChangePin,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
                            side: BorderSide(color: isDark ? AppColors.highlightYellow : AppColors.primary),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          ),
                          child: const Text('Set PIN', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: Icon(Icons.fingerprint, color: isDark ? AppColors.highlightYellow : AppColors.primary),
                  title: Text(
                    'Fingerprint / Biometric Lock',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  subtitle: Text(
                    'Use fingerprint or screen lock to open app',
                    style: TextStyle(color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
                  ),
                  value: _authStatus.biometricEnabled,
                  onChanged: _toggleBiometric,
                ),
                if (_authStatus.isLockEnabled) ...[
                  const Divider(height: 1),
                  SwitchListTile(
                    secondary: Icon(Icons.lock_clock_outlined, color: isDark ? AppColors.highlightOrange : AppColors.info),
                    title: Text(
                      'Auto-Lock in Background',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: isDark ? AppColors.textDark : AppColors.darkText,
                      ),
                    ),
                    subtitle: Text(
                      'Require PIN or fingerprint when returning to app',
                      style: TextStyle(color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
                    ),
                    value: _authStatus.autoLockOnBackground,
                    onChanged: _toggleAutoLock,
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.lock_outline, size: 18),
                        label: const Text('Lock App Now', style: TextStyle(fontWeight: FontWeight.bold)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
                          backgroundColor: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                          side: BorderSide(
                            color: isDark ? AppColors.highlightYellow.withValues(alpha: 0.7) : AppColors.primary,
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: () {
                          Navigator.pop(context);
                          widget.onLockAppRequested?.call();
                        },
                      ),
                    ),
                  ),
                ],
                const Divider(height: 1),
                SwitchListTile(
                  secondary: Icon(Icons.volume_up_outlined, color: isDark ? AppColors.highlightYellow : AppColors.primary),
                  title: Text(
                    'Sound Effects',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  subtitle: Text(
                    'Play chimes on sales saved, stock added, unlock, and alerts',
                    style: TextStyle(color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
                  ),
                  value: _soundEnabled,
                  onChanged: _toggleSoundEffects,
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: Icon(Icons.vibration_outlined, color: isDark ? AppColors.highlightYellow : AppColors.primary),
                  title: Text(
                    'Haptic Feedback',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  subtitle: Text(
                    'Tactile vibrations on unlock, sales, stock updates, and keypad',
                    style: TextStyle(color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
                  ),
                  value: _hapticEnabled,
                  onChanged: _toggleHapticFeedback,
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: Icon(Icons.notifications_active_outlined, color: isDark ? AppColors.highlightOrange : AppColors.warning),
                  title: Text(
                    'Low Stock Popup Alerts',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  subtitle: Text(
                    'Show notification and popup when stock falls below minimum',
                    style: TextStyle(color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
                  ),
                  value: _lowStockAlertsEnabled,
                  onChanged: _toggleLowStockAlerts,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.notification_important_outlined, size: 18),
                      label: const Text('Check Low Stock Now', style: TextStyle(fontWeight: FontWeight.bold)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: isDark ? AppColors.highlightOrange : AppColors.warning,
                        side: BorderSide(
                          color: (isDark ? AppColors.highlightOrange : AppColors.warning).withValues(alpha: 0.7),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      onPressed: _checkLowStockNow,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Database Statistics
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Database Information',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Local SQLite storage with foreign key safety and audit ledger.',
                    style: TextStyle(fontSize: 11, color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
                  ),
                  const Divider(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: _dbStats.entries.map((e) {
                      return Column(
                        children: [
                          Text(
                            '${e.value}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 18,
                              color: isDark ? AppColors.highlightYellow : AppColors.primary,
                            ),
                          ),
                          Text(
                            e.key,
                            style: TextStyle(fontSize: 11, color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),

          // About app
          const Center(
            child: Text(
              'Morning Cafe Business Manager • v1.0.0\nBuilt for Offline Local Operations • Piliyandala, Sri Lanka',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: AppColors.secondaryText),
            ),
          ),
          const SizedBox(height: 30),
        ],
      ),
    );
  }
}
