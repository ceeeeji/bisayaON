import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import 'otp_code_field.dart';

typedef PasswordResetResult = ({String email, String message});

class PasswordRecoveryDialog extends StatefulWidget {
  const PasswordRecoveryDialog._({required this.initialEmail});

  final String initialEmail;

  static Future<PasswordResetResult?> show(
    BuildContext context, {
    required String initialEmail,
  }) => showDialog<PasswordResetResult>(
    context: context,
    barrierDismissible: false,
    // The login route already dims the landing page.
    barrierColor: Colors.transparent,
    builder: (_) => PasswordRecoveryDialog._(initialEmail: initialEmail),
  );

  @override
  State<PasswordRecoveryDialog> createState() => _PasswordRecoveryDialogState();
}

class _PasswordRecoveryDialogState extends State<PasswordRecoveryDialog> {
  final _emailForm = GlobalKey<FormState>();
  final _resetForm = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.initialEmail);
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _busy = false;
  bool _obscure = true;
  String? _address;
  String? _notice;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _confirmation.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    if (_busy || (_address == null && !_emailForm.currentState!.validate())) {
      return;
    }
    final address = _address ?? _email.text.trim().toLowerCase();
    await _run(() async {
      final message = await AuthService.instance.requestPasswordReset(address);
      if (!mounted) return;
      setState(() {
        _address = address;
        _notice = message;
      });
    });
  }

  Future<void> _resetPassword() async {
    if (_busy || !_resetForm.currentState!.validate()) return;
    if (_code.text.length != 6) {
      setState(() => _error = 'Enter the six-digit code from your email.');
      return;
    }
    final address = _address!;
    await _run(() async {
      final message = await AuthService.instance.resetPassword(
        email: address,
        otp: _code.text,
        newPassword: _password.text,
        confirmNewPassword: _confirmation.text,
      );
      if (mounted) {
        Navigator.of(context).pop((email: address, message: message));
      }
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on AuthException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _changeEmail() {
    setState(() {
      _address = null;
      _notice = null;
      _error = null;
      _code.clear();
      _password.clear();
      _confirmation.clear();
      _obscure = true;
    });
  }

  Widget _passwordField({required bool confirm}) {
    return TextFormField(
      controller: confirm ? _confirmation : _password,
      focusNode: confirm ? null : _passwordFocus,
      readOnly: _busy,
      obscureText: _obscure,
      autocorrect: false,
      enableSuggestions: false,
      autofillHints: const [AutofillHints.newPassword],
      textInputAction: confirm ? TextInputAction.done : TextInputAction.next,
      onFieldSubmitted: confirm ? (_) => _resetPassword() : null,
      decoration: InputDecoration(
        labelText: confirm ? 'Confirm new password' : 'New password',
        prefixIcon: const Icon(Icons.lock_outline),
        suffixIcon: confirm
            ? null
            : IconButton(
                tooltip: _obscure ? 'Show passwords' : 'Hide passwords',
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(
                  _obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
      ),
      validator: (value) {
        if (value == null || value.isEmpty) {
          return confirm
              ? 'Confirm your new password.'
              : 'Enter a new password.';
        }
        if (confirm && value != _password.text) {
          return 'Passwords do not match.';
        }
        return null;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final address = _address;
    return PopScope(
      canPop: !_busy,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
        child: Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          backgroundColor: theme.colorScheme.surface,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 16,
          ),
          child: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(28, 28, 28, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: CircleAvatar(
                      radius: 28,
                      backgroundColor: theme.colorScheme.secondaryContainer,
                      child: Icon(
                        Icons.lock_reset,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    address == null
                        ? 'Forgot password?'
                        : 'Reset your password',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (address == null) ...[
                    const Text(
                      'Enter the email address you use for bisayaON.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 18),
                    Form(
                      key: _emailForm,
                      child: TextFormField(
                        controller: _email,
                        autofocus: true,
                        readOnly: _busy,
                        autocorrect: false,
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) => _sendCode(),
                        decoration: const InputDecoration(
                          labelText: 'Email',
                          prefixIcon: Icon(Icons.mail_outline),
                        ),
                        validator: (value) =>
                            RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                                .hasMatch(value?.trim() ?? '')
                            ? null
                            : 'Enter a valid email address.',
                      ),
                    ),
                  ] else ...[
                    Semantics(
                      liveRegion: true,
                      child: Text(_notice!, textAlign: TextAlign.center),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      address,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleSmall,
                    ),
                    Center(
                      child: TextButton(
                        onPressed: _busy ? null : _changeEmail,
                        child: const Text('Change email'),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Center(
                      child: OtpCodeField(
                        controller: _code,
                        enabled: !_busy,
                        textInputAction: TextInputAction.next,
                        onSubmitted: _passwordFocus.requestFocus,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Reset codes expire after 10 minutes.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 18),
                    Form(
                      key: _resetForm,
                      child: Column(
                        children: [
                          _passwordField(confirm: false),
                          const SizedBox(height: 12),
                          _passwordField(confirm: true),
                        ],
                      ),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : address == null
                        ? _sendCode
                        : _resetPassword,
                    child: Text(
                      _busy
                          ? 'Please wait…'
                          : address == null
                          ? 'Send reset code'
                          : 'Reset password',
                    ),
                  ),
                  if (address != null)
                    TextButton(
                      onPressed: _busy ? null : _sendCode,
                      child: const Text('Resend code'),
                    ),
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    child: const Text('Back to login'),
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
