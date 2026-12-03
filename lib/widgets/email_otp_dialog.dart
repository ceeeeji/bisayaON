import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'otp_code_field.dart';

import '../services/auth_service.dart';

class EmailOtpDialog extends StatefulWidget {
  const EmailOtpDialog._({
    required this.initial,
    required this.requestAgain,
    required this.startSession,
  });
  final OtpChallenge initial;
  final Future<OtpChallenge?> Function(OtpChallenge) requestAgain;
  final bool startSession;

  static Future<bool?> show(
    BuildContext context,
    OtpChallenge challenge,
    Future<OtpChallenge?> Function(OtpChallenge) requestAgain, {
    bool overLogin = false,
    bool startSession = true,
  }) => showDialog<bool>(
    context: context,
    barrierDismissible: false,
    barrierColor: overLogin
        ? Colors.transparent
        : Colors.black.withValues(alpha: 0.25),
    builder: (_) => EmailOtpDialog._(
      initial: challenge,
      requestAgain: requestAgain,
      startSession: startSession,
    ),
  );

  @override
  State<EmailOtpDialog> createState() => _EmailOtpDialogState();
}

class _EmailOtpDialogState extends State<EmailOtpDialog> {
  late OtpChallenge _challenge;
  final _code = TextEditingController();
  late final Timer _timer;
  String? _error;
  bool _busy = false;
  bool _locked = false;

  int _secondsTo(DateTime deadline) {
    final ms = deadline.difference(DateTime.now()).inMilliseconds;
    return ms > 0 ? (ms / 1000).ceil() : 0;
  }

  @override
  void initState() {
    super.initState();
    _challenge = widget.initial;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit({bool resend = false}) async {
    if (_busy || _locked) return;
    if (!resend && !RegExp(r'^[0-9]{6}$').hasMatch(_code.text)) {
      setState(() => _error = 'Enter the six digits from your email.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (resend) {
        final next = await widget.requestAgain(_challenge);
        if (!mounted) return;
        if (next != null) {
          setState(() {
            _challenge = next;
            _code.clear();
          });
          return;
        }
        // Login can return a session if verification completed elsewhere.
      } else {
        await AuthService.instance.verifyOtp(
          _challenge,
          _code.text,
          startSession: widget.startSession,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } on AuthException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          // A 429 from verify consumes the challenge. Resume from login later.
          _locked =
              (!resend && error.statusCode == 429) || error.statusCode == 403;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not finish verification. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wait = _secondsTo(_challenge.resendAt);
    final remaining = _secondsTo(_challenge.expiresAt);
    final canVerify = !_busy && !_locked && remaining > 0;
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final paper = theme.colorScheme.surface;
    return PopScope(
      canPop: !_busy,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
        child: Dialog(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 16,
          ),
          child: Container(
            width: 400,
            decoration: BoxDecoration(
              color: paper,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: theme.colorScheme.outlineVariant),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x30677772),
                  blurRadius: 24,
                  offset: Offset(6, 10),
                ),
                BoxShadow(
                  color: Color(0x55ffffff),
                  blurRadius: 7,
                  offset: Offset(-2, -2),
                ),
              ],
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(28, 32, 28, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: theme.colorScheme.secondaryContainer,
                      border: Border.all(
                        color: theme.colorScheme.primary.withValues(alpha: .15),
                      ),
                    ),
                    child: Icon(Icons.lock_outline_rounded, color: accent),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Verify your email',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(_challenge.message, textAlign: TextAlign.center),
                  const SizedBox(height: 18),
                  OtpCodeField(
                    controller: _code,
                    enabled: canVerify,
                    onSubmitted: () => _submit(),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    remaining == 0
                        ? 'Code expired. Request a new code.'
                        : 'Code expires in ${remaining ~/ 60}:${(remaining % 60).toString().padLeft(2, '0')}.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: canVerify ? () => _submit() : null,
                      child: Text(
                        _busy ? 'Please wait…' : 'Verify and continue',
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  TextButton(
                    onPressed: _busy || _locked || wait > 0
                        ? null
                        : () => _submit(resend: true),
                    child: Text(
                      wait == 0 ? 'Resend code' : 'Resend code in ${wait}s',
                    ),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => Navigator.of(context).pop(false),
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
