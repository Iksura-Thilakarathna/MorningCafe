import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/theme/app_theme.dart';

class AppLockScreen extends StatefulWidget {
  final bool hasPin;
  final bool biometricEnabled;
  final Future<bool> Function() onAuthenticateBiometric;
  final Future<bool> Function(String pin) onVerifyPin;
  final VoidCallback onUnlocked;

  const AppLockScreen({
    super.key,
    required this.hasPin,
    required this.biometricEnabled,
    required this.onAuthenticateBiometric,
    required this.onVerifyPin,
    required this.onUnlocked,
  });

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen> {
  static const int _maxFailedAttempts = 5;
  static const int _lockoutSeconds = 30;

  String _pin = '';
  String? _errorText;
  bool _isVerifying = false;
  bool _biometricBusy = false;
  int _failedAttempts = 0;
  DateTime? _lockedUntil;
  Timer? _cooldownTimer;

  @override
  void initState() {
    super.initState();
    if (widget.biometricEnabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _triggerBiometric();
      });
    }
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    super.dispose();
  }

  bool get _isLockedOut => _lockedUntil != null && DateTime.now().isBefore(_lockedUntil!);

  int get _remainingCooldownSeconds {
    if (_lockedUntil == null) return 0;
    final diff = _lockedUntil!.difference(DateTime.now()).inSeconds;
    return diff > 0 ? diff + 1 : 0;
  }

  void _startCooldown() {
    _lockedUntil = DateTime.now().add(const Duration(seconds: _lockoutSeconds));
    _cooldownTimer?.cancel();
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (!_isLockedOut) {
        timer.cancel();
        setState(() {
          _lockedUntil = null;
          _failedAttempts = 0;
          _errorText = null;
        });
      } else {
        setState(() {
          _errorText = 'Too many incorrect PINs. Wait ${_remainingCooldownSeconds}s.';
        });
      }
    });
  }

  Future<void> _triggerBiometric() async {
    if (_biometricBusy || !mounted) return;
    setState(() {
      _biometricBusy = true;
      _errorText = null;
    });
    final success = await widget.onAuthenticateBiometric();
    if (!mounted) return;
    setState(() => _biometricBusy = false);
    if (success) {
      await FeedbackService.instance.loginSuccess();
      if (!mounted) return;
      widget.onUnlocked();
    } else if (!widget.hasPin) {
      FeedbackService.instance.errorAlert();
      setState(() {
        _errorText = 'Fingerprint cancelled or not recognized. Tap to retry.';
      });
    }
  }

  void _onDigitPressed(String digit) async {
    if (_isVerifying || _isLockedOut || _pin.length >= 4) return;
    FeedbackService.instance.keyTap(withSound: true);
    setState(() {
      _errorText = null;
      _pin += digit;
    });

    if (_pin.length == 4) {
      setState(() => _isVerifying = true);
      final ok = await widget.onVerifyPin(_pin);
      if (!mounted) return;
      if (ok) {
        _failedAttempts = 0;
        _lockedUntil = null;
        await FeedbackService.instance.loginSuccess();
        if (!mounted) return;
        widget.onUnlocked();
      } else {
        FeedbackService.instance.errorAlert();
        _failedAttempts++;
        if (_failedAttempts >= _maxFailedAttempts) {
          _startCooldown();
          setState(() {
            _pin = '';
            _isVerifying = false;
            _errorText = 'Too many incorrect PINs. Wait ${_remainingCooldownSeconds}s.';
          });
        } else {
          final remaining = _maxFailedAttempts - _failedAttempts;
          setState(() {
            _pin = '';
            _isVerifying = false;
            _errorText = 'Incorrect PIN ($remaining attempts left).';
          });
        }
      }
    }
  }

  void _onBackspace() {
    if (_isVerifying || _pin.isEmpty) return;
    FeedbackService.instance.keyTap(withSound: true);
    setState(() {
      _errorText = null;
      _pin = _pin.substring(0, _pin.length - 1);
    });
  }

  void _onClear() {
    if (_isVerifying) return;
    FeedbackService.instance.keyTap(withSound: true);
    setState(() {
      _errorText = null;
      _pin = '';
    });
  }

  void _showForgotPinDialog() {
    showDialog<void>(
      context: context,
      builder: (dlgCtx) {
        final isDark = Theme.of(dlgCtx).brightness == Brightness.dark;
        final accent = isDark ? AppColors.highlightYellow : AppColors.primary;
        return AlertDialog(
          title: const Text('Forgot 4-Digit PIN?'),
          content: Text(
            widget.biometricEnabled
                ? 'You can unlock the app using your fingerprint, then change or remove the PIN inside Settings.'
                : 'PIN hashes are securely salted on-device and cannot be viewed in plaintext. You can clear app data in Android Settings only if you have a JSON backup saved.',
          ),
          actions: [
            if (widget.biometricEnabled)
              TextButton.icon(
                icon: Icon(Icons.fingerprint, color: accent),
                label: Text('Use Fingerprint', style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
                onPressed: () {
                  Navigator.pop(dlgCtx);
                  _triggerBiometric();
                },
              ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
              ),
              onPressed: () => Navigator.pop(dlgCtx),
              child: const Text('OK', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.accentGold : AppColors.primary;
    final textColor = isDark ? const Color(0xFFF5E9DA) : AppColors.darkText;
    final subtextColor = isDark ? const Color(0xFFCBB8A6) : AppColors.secondaryText;

    return Scaffold(
      backgroundColor: isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (!isDark)
            Image.asset(
              'assets/images/splash_pattern.png',
              fit: BoxFit.cover,
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0, -0.58),
                radius: 0.55,
                colors: isDark
                    ? const [Color(0x40D97706), Color(0x00140D09)]
                    : const [Color(0xE8FAF7F2), Color(0x30FAF7F2)],
              ),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: (constraints.maxWidth - 48).clamp(0.0, double.infinity),
                      minHeight: (constraints.maxHeight - 32).clamp(0.0, double.infinity),
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Image.asset(
                            isDark
                                ? 'assets/images/logo_emblem_dark.png'
                                : 'assets/images/logo_emblem.png',
                            width: widget.hasPin ? 132 : 176,
                            height: widget.hasPin ? 132 : 176,
                            fit: BoxFit.contain,
                            alignment: Alignment.center,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Morning Cafe',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 21,
                              color: isDark ? const Color(0xFFE5A328) : AppColors.primary,
                              letterSpacing: 0.4,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            widget.hasPin ? 'Enter 4-digit PIN to unlock' : 'Authenticate to access business records',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13, color: subtextColor),
                          ),
                          if (widget.hasPin) ...[
                            const SizedBox(height: 18),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: List.generate(4, (i) {
                                final filled = i < _pin.length;
                                final hasErr = _errorText != null;
                                return Container(
                                  width: 14,
                                  height: 14,
                                  margin: const EdgeInsets.symmetric(horizontal: 8),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: filled ? const Color(0xFFE5A328) : Colors.transparent,
                                    border: Border.all(
                                      color: hasErr
                                          ? (isDark ? AppColors.highlightRed : AppColors.danger)
                                          : (filled
                                              ? const Color(0xFFE5A328)
                                              : (isDark ? const Color(0xFF6B5344) : AppColors.secondaryText)),
                                      width: 1.8,
                                    ),
                                  ),
                                );
                              }),
                            ),
                          ],
                          if (_errorText != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              _errorText!,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: isDark ? AppColors.highlightRed : AppColors.danger,
                              ),
                            ),
                          ] else
                            const SizedBox(height: 22),
                          if (widget.hasPin) ...[
                            _buildKeypad(isDark, accentColor, textColor, subtextColor),
                            const SizedBox(height: 12),
                            TextButton(
                              onPressed: _showForgotPinDialog,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                'Forgot PIN?',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: subtextColor,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            if (widget.biometricEnabled) ...[
                              const SizedBox(height: 12),
                              InkWell(
                                borderRadius: BorderRadius.circular(32),
                                onTap: _biometricBusy ? null : _triggerBiometric,
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Icon(
                                    Icons.fingerprint,
                                    size: 40,
                                    color: _biometricBusy ? accentColor : subtextColor,
                                  ),
                                ),
                              ),
                            ],
                          ] else if (widget.biometricEnabled) ...[
                            const SizedBox(height: 8),
                            ElevatedButton.icon(
                              icon: Icon(
                                Icons.fingerprint,
                                size: 24,
                                color: isDark ? const Color(0xFF160E0A) : Colors.white,
                              ),
                              label: Text(_biometricBusy ? 'Checking...' : 'Unlock with Fingerprint'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
                                foregroundColor: isDark ? const Color(0xFF160E0A) : Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 14),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                              onPressed: _biometricBusy ? null : _triggerBiometric,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKeypad(bool isDark, Color accentColor, Color textColor, Color subtextColor) {
    final rows = const [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
    ];

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 276),
      child: Column(
        children: [
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: row.map((d) => _buildDigitButton(d, isDark, textColor)).toList(),
              ),
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildActionButton(
                icon: Icons.close_rounded,
                color: const Color(0xFFE5A328),
                tooltip: 'Clear',
                isDark: isDark,
                onTap: _onClear,
              ),
              _buildDigitButton('0', isDark, textColor),
              _buildActionButton(
                icon: Icons.backspace_outlined,
                color: const Color(0xFFE5A328),
                tooltip: 'Backspace',
                isDark: isDark,
                onTap: _onBackspace,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDigitButton(String digit, bool isDark, Color textColor) {
    return SizedBox(
      width: 82,
      height: 54,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          backgroundColor: isDark ? const Color(0xFF1D130D) : AppColors.cardLight,
          foregroundColor: textColor,
          side: BorderSide(
            color: isDark ? const Color(0xFF3E291D) : AppColors.borderLight,
            width: 1.2,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          padding: EdgeInsets.zero,
        ),
        onPressed: _isVerifying ? null : () => _onDigitPressed(digit),
        child: Text(
          digit,
          style: TextStyle(fontSize: 21, fontWeight: FontWeight.w500, color: textColor),
        ),
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required Color color,
    required String tooltip,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: 82,
      height: 54,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          backgroundColor: isDark ? const Color(0xFF1D130D) : AppColors.cardLight,
          foregroundColor: color,
          side: BorderSide(
            color: isDark ? const Color(0xFF3E291D) : AppColors.borderLight,
            width: 1.2,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          padding: EdgeInsets.zero,
        ),
        onPressed: onTap,
        child: Tooltip(
          message: tooltip,
          child: Icon(icon, size: 22, color: color),
        ),
      ),
    );
  }
}
