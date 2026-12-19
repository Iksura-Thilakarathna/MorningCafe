import 'dart:async';
import 'package:flutter/material.dart';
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
      widget.onUnlocked();
    } else if (!widget.hasPin) {
      setState(() {
        _errorText = 'Fingerprint cancelled or not recognized. Tap to retry.';
      });
    }
  }

  void _onDigitPressed(String digit) async {
    if (_isVerifying || _isLockedOut || _pin.length >= 4) return;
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
        widget.onUnlocked();
      } else {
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
    setState(() {
      _errorText = null;
      _pin = _pin.substring(0, _pin.length - 1);
    });
  }

  void _onClear() {
    if (_isVerifying) return;
    setState(() {
      _errorText = null;
      _pin = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final textColor = isDark ? AppColors.textDark : AppColors.darkText;
    final subtextColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    return Scaffold(
      backgroundColor: isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: (constraints.maxWidth - 48).clamp(0.0, double.infinity),
                  minHeight: (constraints.maxHeight - 40).clamp(0.0, double.infinity),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: isDark ? AppColors.borderDark : AppColors.borderLight,
                            width: 1.5,
                          ),
                        ),
                        padding: const EdgeInsets.all(6),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Image.asset(
                            'assets/images/logo.png',
                            width: widget.hasPin ? 84 : 124,
                            height: widget.hasPin ? 84 : 124,
                            fit: BoxFit.contain,
                            alignment: Alignment.center,
                          ),
                        ),
                      ),
                const SizedBox(height: 16),
                Text(
                  'Morning Cafe',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 20,
                    color: accentColor,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.hasPin ? 'Enter 4-digit PIN to unlock' : 'Authenticate to access business records',
                  style: TextStyle(fontSize: 13, color: subtextColor),
                ),
                if (widget.hasPin) ...[
                  const SizedBox(height: 22),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(4, (i) {
                      final filled = i < _pin.length;
                      final hasErr = _errorText != null;
                      return Container(
                        width: 18,
                        height: 18,
                        margin: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: filled
                              ? accentColor
                              : Colors.transparent,
                          border: Border.all(
                            color: hasErr
                                ? (isDark ? AppColors.highlightRed : AppColors.danger)
                                : (filled ? accentColor : subtextColor),
                            width: 2,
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
                  const SizedBox(height: 28),
                if (widget.hasPin) ...[
                  _buildKeypad(isDark, accentColor, textColor, subtextColor),
                  if (widget.biometricEnabled) ...[
                    const SizedBox(height: 14),
                    TextButton.icon(
                      icon: Icon(Icons.fingerprint, color: accentColor, size: 22),
                      label: Text(
                        'Unlock with Fingerprint',
                        style: TextStyle(color: accentColor, fontWeight: FontWeight.bold),
                      ),
                      onPressed: _biometricBusy ? null : _triggerBiometric,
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
                      backgroundColor: accentColor,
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
    );
  }

  Widget _buildKeypad(bool isDark, Color accentColor, Color textColor, Color subtextColor) {
    final rows = const [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
    ];

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 280),
      child: Column(
        children: [
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: row.map((d) => _buildDigitButton(d, isDark, textColor)).toList(),
              ),
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildActionKey(
                icon: widget.biometricEnabled && _pin.isEmpty ? Icons.fingerprint : Icons.clear_all,
                color: widget.biometricEnabled && _pin.isEmpty ? accentColor : subtextColor,
                tooltip: widget.biometricEnabled && _pin.isEmpty ? 'Fingerprint' : 'Clear',
                onTap: () {
                  if (widget.biometricEnabled && _pin.isEmpty) {
                    _triggerBiometric();
                  } else {
                    _onClear();
                  }
                },
              ),
              _buildDigitButton('0', isDark, textColor),
              _buildActionKey(
                icon: Icons.backspace_outlined,
                color: subtextColor,
                tooltip: 'Backspace',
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
      width: 68,
      height: 58,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          backgroundColor: isDark ? AppColors.cardDark : AppColors.cardLight,
          foregroundColor: textColor,
          side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight, width: 1.2),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          padding: EdgeInsets.zero,
        ),
        onPressed: _isVerifying ? null : () => _onDigitPressed(digit),
        child: Text(
          digit,
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: textColor),
        ),
      ),
    );
  }

  Widget _buildActionKey({
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: 68,
      height: 58,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: Icon(icon, size: 26, color: color),
        ),
      ),
    );
  }
}
