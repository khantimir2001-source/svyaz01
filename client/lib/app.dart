import 'package:flutter/material.dart';
import 'auth/auth_service.dart';
import 'core/palette.dart';
import 'core/theme.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'services/push_notification_service.dart';

class SvyazApp extends StatefulWidget {
  const SvyazApp({super.key});
  @override
  State<SvyazApp> createState() => _SvyazAppState();
}

class _SvyazAppState extends State<SvyazApp> {
  final AuthService _auth = AuthService();
  bool _loading = true;
  bool _signedIn = false;
  @override
  void initState() {
    super.initState();
    SvyazThemeController.instance.addListener(_onThemeChanged);
    _restore();
  }

  @override
  void dispose() {
    SvyazThemeController.instance.removeListener(_onThemeChanged);
    super.dispose();
  }

  /// Цвета берутся из Pal при построении, поэтому после смены темы
  /// пересобираем всё дерево, не сбрасывая навигацию.
  void _onThemeChanged() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      void rebuild(Element element) {
        element.markNeedsBuild();
        element.visitChildren(rebuild);
      }

      (context as Element).visitChildren(rebuild);
    });
  }

  Future<void> _restore() async {
    final ok = await _auth.restoreSession();
    if (!mounted) return;
    if (ok) await _registerPush();
    if (!mounted) return;
    setState(() {
      _signedIn = ok;
      _loading = false;
    });
  }

  Future<void> _onSignedIn() async {
    await _registerPush();
    if (mounted) setState(() => _signedIn = true);
  }

  Future<void> _registerPush() async {
    try {
      await PushNotificationService.instance.initialize();
      await PushNotificationService.instance.registerCurrentDevice();
    } catch (e) {
      debugPrint('свяzь: push пока недоступен: $e');
    }
  }

  Future<void> _logout() async {
    await PushNotificationService.instance.unregisterCurrentDevice();
    await _auth.logout();
    if (mounted) setState(() => _signedIn = false);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'свяzь',
        debugShowCheckedModeBanner: false,
        theme: SvyazTheme.build(),
        home: _loading
            ? Scaffold(
                body: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: Image.asset('assets/branding/svyaz_logo.png',
                        width: 116, height: 116, fit: BoxFit.cover),
                  ),
                  const SizedBox(height: 22),
                  const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2.4)),
                ])),
              )
            : _signedIn
                ? HomeScreen(
                    onLogout: _logout,
                    username: _auth.currentUser?['username']?.toString() ?? '')
                : AuthScreen(auth: _auth, onAuthenticated: _onSignedIn),
      );
}
