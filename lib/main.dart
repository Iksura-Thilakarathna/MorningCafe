import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';
import 'app/home_navigation_screen.dart';
import 'core/database/database_helper.dart';
import 'core/services/auth_service.dart';
import 'core/services/feedback_service.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/app_lock_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: MorningCafeApp()));
}

/// Lightweight scroll behavior tailored for smooth 60fps scrolling on budget Android Go devices.
/// Eliminates the GPU stretch-overscroll shader mesh deformation and uses lightweight physics.
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) {
    // Return child directly to disable stretch_effect.frag shader compilation
    return child;
  }

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
  }
}

class MorningCafeApp extends StatefulWidget {
  const MorningCafeApp({super.key});

  @override
  State<MorningCafeApp> createState() => _MorningCafeAppState();
}

class _MorningCafeAppState extends State<MorningCafeApp> with WidgetsBindingObserver {
  final AuthService _authService = AuthService();

  ThemeMode _themeMode = ThemeMode.light;
  AuthStatus _authStatus = const AuthStatus(
    hasPin: false,
    biometricEnabled: false,
    autoLockOnBackground: true,
  );
  bool _isAuthenticated = false;
  bool _checkingAuth = true;
  bool _isAuthenticatingBiometric = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSettingsAndCheckAuth();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused &&
        !_isAuthenticatingBiometric &&
        !AuthService.suppressAutoLock &&
        _authStatus.isLockEnabled &&
        _authStatus.autoLockOnBackground &&
        _isAuthenticated) {
      setState(() {
        _isAuthenticated = false;
      });
    }
  }

  Future<void> _loadSettingsAndCheckAuth() async {
    final minDelay = Future<void>.delayed(const Duration(milliseconds: 550));
    final db = await DatabaseHelper.instance.database;

    // Load theme
    final themeRes = await db.query('app_settings', where: 'key = ?', whereArgs: ['theme_mode']);
    if (themeRes.isNotEmpty) {
      final val = themeRes.first['value'] as String?;
      if (val == 'dark') {
        _themeMode = ThemeMode.dark;
      } else if (val == 'system') {
        _themeMode = ThemeMode.system;
      } else {
        _themeMode = ThemeMode.light;
      }
    }

    final status = await _authService.getAuthStatus();
    await FeedbackService.instance.init();
    await minDelay;

    if (mounted) {
      setState(() {
        _authStatus = status;
        _isAuthenticated = !status.isLockEnabled;
        _checkingAuth = false;
      });
    }
  }

  Future<void> _refreshAuthStatus() async {
    final status = await _authService.getAuthStatus();
    if (mounted) {
      setState(() => _authStatus = status);
    }
  }

  Future<bool> _authenticateBiometric() async {
    _isAuthenticatingBiometric = true;
    try {
      final supported = await _authService.isBiometricHardwareSupported();
      if (!supported) {
        if (!_authStatus.hasPin && mounted) {
          // Avoid trapping owner if hardware was disabled and no PIN exists
          setState(() => _isAuthenticated = true);
        }
        return false;
      }
      return await _authService.authenticateWithBiometrics();
    } finally {
      _isAuthenticatingBiometric = false;
    }
  }

  void _lockAppNow() async {
    await _refreshAuthStatus();
    if (_authStatus.isLockEnabled && mounted) {
      setState(() {
        _isAuthenticated = false;
      });
    }
  }

  void _onThemeModeChanged(ThemeMode mode) async {
    setState(() => _themeMode = mode);
    final db = await DatabaseHelper.instance.database;
    await db.insert('app_settings', {'key': 'theme_mode', 'value': mode.name}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Widget build(BuildContext context) {
    final showLock = !_checkingAuth && !_isAuthenticated && _authStatus.isLockEnabled;
    return MaterialApp(
      title: 'Morning Cafe Business Manager',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const AppScrollBehavior(),
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: _themeMode,
      home: _checkingAuth
          ? Builder(
              builder: (ctx) {
                final isDark = Theme.of(ctx).brightness == Brightness.dark;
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
                            center: const Alignment(0, -0.1),
                            radius: 0.72,
                            colors: isDark
                                ? const [Color(0x38D97706), Color(0xFF140D09)]
                                : const [Color(0xF5FAF7F2), Color(0x10FAF7F2)],
                          ),
                        ),
                      ),
                      SafeArea(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 28),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Image.asset(
                                  isDark
                                      ? 'assets/images/logo_emblem_dark.png'
                                      : 'assets/images/logo_emblem.png',
                                  width: 185,
                                  height: 185,
                                  fit: BoxFit.contain,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  'The Home of Hot & Juicy\nSausage Buns...',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    height: 1.38,
                                    fontWeight: FontWeight.w500,
                                    color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                                  ),
                                ),
                                const SizedBox(height: 30),
                                SizedBox(
                                  width: 28,
                                  height: 28,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.8,
                                    color: isDark ? AppColors.highlightYellow : AppColors.accentGold,
                                    backgroundColor: (isDark ? AppColors.highlightYellow : AppColors.accentGold)
                                        .withValues(alpha: 0.18),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            )
          : showLock
              ? AppLockScreen(
              hasPin: _authStatus.hasPin,
              biometricEnabled: _authStatus.biometricEnabled,
              onAuthenticateBiometric: _authenticateBiometric,
              onVerifyPin: _authService.verifyPin,
              onUnlocked: () {
                if (mounted) {
                  setState(() {
                    _isAuthenticated = true;
                    _checkingAuth = false;
                  });
                }
              },
            )
          : HomeNavigationScreen(
              currentThemeMode: _themeMode,
              onThemeModeChanged: _onThemeModeChanged,
              onSecuritySettingsChanged: _refreshAuthStatus,
              onLockAppRequested: _lockAppNow,
            ),
    );
  }
}
