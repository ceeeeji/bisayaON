import 'package:flutter/material.dart';

import 'screens/dashboard_screen.dart';
import 'screens/admin_screen.dart';
import 'screens/landing_screen.dart';
import 'screens/register_screen.dart';
import 'services/auth_service.dart';
import 'theme/app_theme.dart';
import 'widgets/login_dialog.dart';

class BisayaReaderApp extends StatefulWidget {
  const BisayaReaderApp({super.key});
  @override
  State<BisayaReaderApp> createState() => _BisayaReaderAppState();
}

class _BisayaReaderAppState extends State<BisayaReaderApp> with WidgetsBindingObserver {
  final _navigatorKey = GlobalKey<NavigatorState>();
  bool _wasSignedIn = AuthService.instance.isSignedIn;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AuthService.instance.addListener(_onSessionChanged);
    AuthService.instance.restoreSession();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) AuthService.instance.expireIfNeeded();
  }

  void _onSessionChanged() {
    final signedIn = AuthService.instance.isSignedIn;
    if (_wasSignedIn && !signedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !AuthService.instance.isSignedIn) {
          _navigatorKey.currentState?.pushNamedAndRemoveUntil('/', (_) => false);
        }
      });
    }
    _wasSignedIn = signedIn;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AuthService.instance.removeListener(_onSessionChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'bisayaON',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      builder: (context, child) => _SessionBootstrap(child: child!),
      routes: {
        '/dashboard': (_) => const _DashboardGate(),
        '/dashboard-preview': (_) => const _DashboardGate(),
      },
      home: const _LandingPage(),
    );
  }
}

// Keep the route intact while checking a saved session. No protected content
// is displayed before the backend has accepted the token.
class _SessionBootstrap extends StatelessWidget {
  const _SessionBootstrap({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final auth = AuthService.instance;
    return AnimatedBuilder(
      animation: auth,
      builder: (context, _) {
        if (auth.initialized && auth.restoreError == null) return child;
        final error = auth.restoreError;
        return Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (error == null) ...[
                      const CircularProgressIndicator(),
                      const SizedBox(height: 20),
                      const Text('Checking your session…'),
                    ] else ...[
                      const Icon(Icons.cloud_off_rounded, size: 40),
                      const SizedBox(height: 16),
                      Text(error, textAlign: TextAlign.center),
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: () => auth.restoreSession(),
                        child: const Text('Try again'),
                      ),
                      TextButton(
                        onPressed: auth.logout,
                        child: const Text('Clear session and return to sign in'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DashboardGate extends StatelessWidget {
  const _DashboardGate();
  @override
  Widget build(BuildContext context) {
    final auth = AuthService.instance;
    return AnimatedBuilder(
      animation: auth,
      builder: (context, _) {
        final user = auth.user;
        if (user == null) return const _LandingPage();
        if (user.role == 'admin') return AdminScreen(key: ValueKey(user.id), user: user, onLogout: auth.logout);
        return DashboardScreen(key: ValueKey(user.id), user: user, onLogout: auth.logout);
      },
    );
  }
}

class _LandingPage extends StatelessWidget {
  const _LandingPage();

  Future<void> _openLogin(BuildContext context) async {
    if (AuthService.instance.isSignedIn) {
      Navigator.of(context).pushNamedAndRemoveUntil('/dashboard', (_) => false);
      return;
    }
    final success = await LoginDialog.show(
      context, onRegister: () => _openRegistration(context),
    );
    if (!context.mounted || success != true || !AuthService.instance.isSignedIn) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/dashboard', (_) => false);
  }

  Future<void> _openRegistration(BuildContext context) async {
    final shouldOpenLogin = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (registrationContext) => RegisterScreen(
          onLogin: () => Navigator.of(registrationContext).pop(true),
        ),
      ),
    );
    if (context.mounted && shouldOpenLogin == true) await _openLogin(context);
  }

  @override
  Widget build(BuildContext context) {
    return LandingScreen(
      onLogin: () => _openLogin(context),
      onRegister: () => _openRegistration(context),
    );
  }
}
