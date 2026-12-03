import 'dart:ui';

import 'package:flutter/material.dart';

import 'reader_surface.dart';
import 'workspace_ui.dart';
import 'password_recovery_dialog.dart';
import 'email_otp_dialog.dart';

import '../theme/app_theme.dart';
import '../services/auth_service.dart';

class LoginDialog extends StatefulWidget {
  const LoginDialog({super.key, required this.onRegister});

  final VoidCallback onRegister;

  static Future<bool?> show(
    BuildContext context, {
    required VoidCallback onRegister,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.25),
      builder: (_) => LoginDialog(onRegister: onRegister),
    );
  }

  @override
  State<LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends State<LoginDialog> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();
  bool _showingChild = false;
  bool _credentialsRejected = false;
  bool _hidePassword = true;
  bool _isSubmitting = false;
  String? _errorMessage;
  String? _resetMessage;

  @override
  void dispose() {
    _emailFocus.dispose();
    _passwordFocus.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSubmitting || !_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _isSubmitting = true;
      _resetMessage = null;
      _credentialsRejected = false;
      _errorMessage = null;
    });
    try {
      final identifier = _emailController.text;
      final password = _passwordController.text;
      final challenge = await AuthService.instance.login(
        email: identifier,
        password: password,
      );
      if (!mounted) return;
      if (challenge != null) {
        setState(() => _showingChild = true);
        final verified = await EmailOtpDialog.show(
          context,
          challenge,
          (current) => AuthService.instance.requestOtpAgain(
            current,
            identifier,
            password,
          ),
          overLogin: true,
        );
        if (!mounted || verified != true) return;
      }
      Navigator.of(context).pop(true);
    } on AuthException catch (error) {
      if (mounted) {
        setState(() {
          _errorMessage = error.message;
          _credentialsRejected = error.statusCode == 401;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _errorMessage = 'Could not log in. Please try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _showingChild = false;
        });
        if (_errorMessage != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_isSubmitting) _passwordFocus.requestFocus();
          });
        }
      }
    }
  }

  void _clearServerError(String _) {
    if (_errorMessage == null && !_credentialsRejected) return;
    setState(() {
      _errorMessage = null;
      _credentialsRejected = false;
    });
  }

  Future<void> _recoverPassword() async {
    if (_isSubmitting || _showingChild) return;
    final identifier = _emailController.text.trim();
    setState(() => _showingChild = true);
    final result = await PasswordRecoveryDialog.show(
      context,
      initialEmail: identifier.contains('@') ? identifier : '',
    );
    if (!mounted) return;
    setState(() {
      _showingChild = false;
      if (result != null) {
        _emailController.text = result.email;
        _passwordController.clear();
        _hidePassword = true;
        _errorMessage = null;
        _credentialsRejected = false;
        _resetMessage = result.message;
      }
    });
    if (result != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _passwordFocus.requestFocus();
      });
    }
  }

  Future<void> _showLoginHelp({
    required String title,
    required String message,
  }) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Back to login'),
          ),
        ],
      ),
    );
  }

  void _openRegistration() {
    if (_isSubmitting) return;
    final onRegister = widget.onRegister;
    Navigator.of(context).pop();
    onRegister();
  }

  @override
  Widget build(BuildContext context) {
    if (_showingChild) return const SizedBox.shrink();
    final inset = MediaQuery.sizeOf(context).width < 520 ? 20.0 : 32.0;
    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
      child: Dialog(
        clipBehavior: Clip.antiAlias,
        backgroundColor: Theme.of(context).colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            padding: EdgeInsets.zero,
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ReaderSurface(
                    radius: 0,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(inset, 24, inset - 8, 28),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Expanded(
                                child: BrandMark(onDark: true, compact: true),
                              ),
                              IconButton(
                                onPressed: _isSubmitting
                                    ? null
                                    : () => Navigator.of(context).pop(),
                                tooltip: 'Close login',
                                icon: const Icon(
                                  Icons.close,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 26),
                          Text(
                            'Welcome back',
                            style: Theme.of(context).textTheme.headlineMedium
                                ?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -.7,
                                ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Log in with your email or username.',
                            style: TextStyle(color: Color(0xFFDFECE6)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(inset, 24, inset, inset),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextFormField(
                          controller: _emailController,
                          focusNode: _emailFocus,
                          readOnly: _isSubmitting,
                          onChanged: _clearServerError,
                          keyboardType: TextInputType.text,
                          autofillHints: const [AutofillHints.username],
                          textInputAction: TextInputAction.next,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: InputDecoration(
                            errorText: _credentialsRejected
                                ? 'Check your sign-in details.'
                                : null,
                            errorBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                color: AppTheme.error,
                                width: 2,
                              ),
                            ),
                            focusedErrorBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                color: AppTheme.error,
                                width: 2,
                              ),
                            ),
                            labelText: 'Username or email',
                            hintText: 'Enter your email or username',
                            prefixIcon: Icon(Icons.mail_outline),
                          ),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Enter your email or username.';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 18),
                        TextFormField(
                          controller: _passwordController,
                          focusNode: _passwordFocus,
                          readOnly: _isSubmitting,
                          onChanged: _clearServerError,
                          obscureText: _hidePassword,
                          autofillHints: const [AutofillHints.password],
                          textInputAction: TextInputAction.done,
                          autocorrect: false,
                          enableSuggestions: false,
                          onFieldSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            errorText: _credentialsRejected
                                ? 'Check your sign-in details.'
                                : null,
                            errorBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                color: AppTheme.error,
                                width: 2,
                              ),
                            ),
                            focusedErrorBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                color: AppTheme.error,
                                width: 2,
                              ),
                            ),
                            labelText: 'Password',
                            hintText: 'Enter your password',
                            prefixIcon: const Icon(Icons.lock_outline),
                            suffixIcon: IconButton(
                              onPressed: () {
                                setState(() {
                                  _hidePassword = !_hidePassword;
                                });
                              },
                              tooltip: _hidePassword
                                  ? 'Show password'
                                  : 'Hide password',
                              icon: Icon(
                                _hidePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                            ),
                          ),
                          validator: (value) {
                            if (value == null || value.isEmpty) {
                              return 'Please enter your password.';
                            }

                            return null;
                          },
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _isSubmitting ? null : _recoverPassword,
                            child: const Text('Forgot password?'),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (_resetMessage != null) ...[
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              _resetMessage!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (_errorMessage != null) ...[
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AppTheme.error.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppTheme.error),
                            ),
                            child: Text(
                              _errorMessage!,
                              style: TextStyle(
                                color: AppTheme.error,
                                fontSize: 13,
                                height: 1.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),
                        ],
                        OutlinedButton(
                          onPressed: _isSubmitting
                              ? null
                              : () => _showLoginHelp(
                                  title: 'Google sign-in',
                                  message: 'Google sign-in is unavailable. Use your registered email and password to log in to bisayaON.',
                                ),
                          style: OutlinedButton.styleFrom(
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .surface,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Image.asset(
                                'assets/branding/google_g.png',
                                width: 20,
                                height: 20,
                                fit: BoxFit.contain,
                                excludeFromSemantics: true,
                              ),
                              const SizedBox(width: 10),
                              const Flexible(
                                child: Text(
                                  'Continue with Google',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        FilledButton(
                          onPressed: _isSubmitting ? null : _submit,
                          child: Text(_isSubmitting ? 'Logging in…' : 'Log In'),
                        ),
                        const SizedBox(height: 24),
                        Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 4,
                          children: [
                            const Text(
                              'Don’t have an account?',
                              style: TextStyle(
                                color: AppTheme.textSecondary,
                                fontSize: 13,
                              ),
                            ),
                            TextButton(
                              onPressed: _isSubmitting
                                  ? null
                                  : _openRegistration,
                              child: const Text('Create an account'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
