import 'package:flutter/material.dart';

import '../widgets/reader_surface.dart';
import '../widgets/email_otp_dialog.dart';

import '../theme/app_theme.dart';
import '../services/auth_service.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key, required this.onLogin});

  final VoidCallback onLogin;

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();

  final _usernameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  bool _hidePassword = true;
  bool _hideConfirmation = true;
  bool _isSubmitting = false;
  String? _errorMessage;
  bool _privacyAcknowledged = false;

  @override
  void dispose() {
    _usernameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _showPrivacyNotice() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          scrollable: true,
          title: const Text('Privacy Policy'),
          content: const SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'How bisayaON handles your information',
                  style: TextStyle(color: AppTheme.textSecondary),
                ),
                Divider(height: 32),
                _PolicySection(
                  'Account information',
                  'We keep your username, email address, password hash, and the date you accept this notice to provide and protect your account. Your password is not stored in plain text.',
                ),
                _PolicySection(
                  'How we use this information',
                  'We use your details to sign you in, send verification and password-reset codes, and maintain account security. Administrator activity logs record account and security actions.',
                ),
                _PolicySection(
                  'Images and document history',
                  'An image you select stays on your device until you scan it. Scanning sends it to the server and saves the extracted text and scan details in your history. You can choose whether to keep the original image. You can delete a history entry and any image stored with it.',
                ),
                _PolicySection(
                  'Translation and speech',
                  'Translation text is processed through our translation provider, Google Gemini. You can choose whether to save translations to your history. Speech is generated when you request it and is not stored as an audio file in your account.',
                ),
                _PolicySection(
                  'Your choices',
                  'You can hide Document History, turn off optional image and translation saving, delete individual saved items, or permanently delete your account from the Account page. Hiding history does not delete its records. Account deletion removes your saved content; activity events may remain without a link to your account. For access or correction of account information, contact the bisayaON project team.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showRegistrationSuccess() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Account verified'),
        content: TweenAnimationBuilder<double>(
          tween: Tween(begin: 4, end: 0),
          duration: const Duration(seconds: 4),
          builder: (context, remaining, child) => Text(
            'Your account is ready. Returning to the landing page in ${remaining.ceil()}…',
          ),
          onEnd: () {
            if (dialogContext.mounted) Navigator.of(dialogContext).pop();
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Go to landing page'),
          ),
        ],
      ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _submit() async {
    if (_isSubmitting || !_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });
    try {
      final email = _emailController.text;
      final password = _passwordController.text;
      final challenge = await AuthService.instance.register(
        username: _usernameController.text,
        email: email,
        password: password,
        privacyAccepted: _privacyAcknowledged,
      );
      if (!mounted) return;
      final verified = await EmailOtpDialog.show(
        context,
        challenge,
        (current) => AuthService.instance.requestOtpAgain(
          current,
          email,
          password,
          startSession: false,
        ),
        startSession: false,
      );
      if (!mounted) return;
      // Verification creates the account, then sign-in remains an explicit step.
      if (verified == true) await _showRegistrationSuccess();
    } on AuthException catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } catch (_) {
      if (mounted)
        setState(
          () => _errorMessage =
              'Could not create your account. Please try again.',
        );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: _RegistrationLayout(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Create your account',
                      textAlign: TextAlign.start,
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            fontSize: 32,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.8,
                          ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Start reading, translating, and listening '
                      'with bisayaON.',
                      textAlign: TextAlign.start,
                      style: TextStyle(
                        color: AppTheme.textSecondary,
                        fontSize: 15,
                        height: 1.6,
                      ),
                    ),
                    const SizedBox(height: 32),
                    TextFormField(
                      style: const TextStyle(fontSize: 15),
                      controller: _usernameController,
                      enabled: !_isSubmitting,
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 17,
                        ),
                        labelStyle: TextStyle(
                          fontSize: 15,
                          color: AppTheme.textSecondary,
                        ),
                        hintStyle: TextStyle(
                          fontSize: 15,
                          color: AppTheme.textSecondary,
                        ),
                        labelText: 'Username',
                        hintText: 'Choose a username',
                        prefixIcon: Icon(Icons.person_outline),
                      ),
                      validator: (value) {
                        final username = value?.trim() ?? '';

                        if (username.isEmpty) {
                          return 'Please enter a username.';
                        }

                        if (username.length > 50) {
                          return 'Use at most 50 characters.';
                        }

                        if (username.length < 3) {
                          return 'Use at least 3 characters.';
                        }

                        if (!RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(username)) {
                          return 'Use letters, numbers, and '
                              'underscores only.';
                        }

                        return null;
                      },
                    ),
                    const SizedBox(height: 18),
                    TextFormField(
                      style: const TextStyle(fontSize: 15),
                      controller: _emailController,
                      enabled: !_isSubmitting,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.email],
                      autocorrect: false,
                      decoration: const InputDecoration(
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 17,
                        ),
                        labelStyle: TextStyle(
                          fontSize: 15,
                          color: AppTheme.textSecondary,
                        ),
                        hintStyle: TextStyle(
                          fontSize: 15,
                          color: AppTheme.textSecondary,
                        ),
                        labelText: 'Email',
                        hintText: 'Enter your email address',
                        prefixIcon: Icon(Icons.mail_outline),
                        helperText: 'Use this email to log in.',
                      ),
                      validator: (value) {
                        final email = value?.trim() ?? '';

                        if (email.isEmpty) {
                          return 'Please enter your email.';
                        }

                        if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                            .hasMatch(email)) {
                          return 'Please enter a valid email address.';
                        }

                        return null;
                      },
                    ),
                    const SizedBox(height: 18),
                    TextFormField(
                      style: const TextStyle(fontSize: 15),
                      controller: _passwordController,
                      enabled: !_isSubmitting,
                      obscureText: _hidePassword,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.newPassword],
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 17,
                        ),
                        labelStyle: const TextStyle(
                          fontSize: 15,
                          color: AppTheme.textSecondary,
                        ),
                        hintStyle: const TextStyle(
                          fontSize: 15,
                          color: AppTheme.textSecondary,
                        ),
                        labelText: 'Password',
                        hintText: 'Create a password',
                        helperText: 'Use at least 8 characters.',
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
                          return 'Please enter a password.';
                        }

                        if (value.length > 128) {
                          return 'Use at most 128 characters.';
                        }

                        if (value.length < 8) {
                          return 'Use at least 8 characters.';
                        }

                        return null;
                      },
                    ),
                    const SizedBox(height: 18),
                    TextFormField(
                      style: const TextStyle(fontSize: 15),
                      controller: _confirmPasswordController,
                      enabled: !_isSubmitting,
                      obscureText: _hideConfirmation,
                      textInputAction: TextInputAction.done,
                      autocorrect: false,
                      enableSuggestions: false,
                      onFieldSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 17,
                        ),
                        labelStyle: const TextStyle(
                          fontSize: 15,
                          color: AppTheme.textSecondary,
                        ),
                        hintStyle: const TextStyle(
                          fontSize: 15,
                          color: AppTheme.textSecondary,
                        ),
                        labelText: 'Confirm password',
                        hintText: 'Enter your password again',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          onPressed: () {
                            setState(() {
                              _hideConfirmation = !_hideConfirmation;
                            });
                          },
                          tooltip: _hideConfirmation
                              ? 'Show password'
                              : 'Hide password',
                          icon: Icon(
                            _hideConfirmation
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return 'Please confirm your password.';
                        }

                        if (value != _passwordController.text) {
                          return 'The passwords do not match.';
                        }

                        return null;
                      },
                    ),
                    const SizedBox(height: 24),
                    FormField<bool>(
                      initialValue: false,
                      validator: (_) {
                        if (!_privacyAcknowledged) {
                          return 'Please read and acknowledge '
                              'the Privacy Policy.';
                        }

                        return null;
                      },
                      builder: (field) {
                        const sentenceStyle = TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 14,
                          height: 1.5,
                        );

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Checkbox(
                                  value: _privacyAcknowledged,
                                  activeColor: AppTheme.primary,
                                  semanticLabel:
                                      'I have read the Privacy Policy',
                                  onChanged: (value) {
                                    final acknowledged = value ?? false;

                                    setState(() {
                                      _privacyAcknowledged = acknowledged;
                                    });

                                    field.didChange(acknowledged);

                                    if (field.hasError) {
                                      field.validate();
                                    }
                                  },
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 13),
                                    child: Text.rich(
                                      TextSpan(
                                        style: sentenceStyle,
                                        children: [
                                          const TextSpan(
                                            text: 'I have read the ',
                                          ),
                                          WidgetSpan(
                                            alignment:
                                                PlaceholderAlignment.baseline,
                                            baseline: TextBaseline.alphabetic,
                                            child: InkWell(
                                              onTap: _showPrivacyNotice,
                                              mouseCursor:
                                                  SystemMouseCursors.click,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                              child: const Text(
                                                'Privacy Policy',
                                                style: TextStyle(
                                                  color: AppTheme.primary,
                                                  fontSize: 14,
                                                  height: 1.5,
                                                  fontWeight: FontWeight.w600,
                                                  decoration:
                                                      TextDecoration.underline,
                                                  decorationColor:
                                                      AppTheme.primary,
                                                ),
                                              ),
                                            ),
                                          ),
                                          const TextSpan(text: '.'),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (field.hasError)
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 12,
                                  top: 4,
                                ),
                                child: Text(
                                  field.errorText!,
                                  style: const TextStyle(
                                    color: AppTheme.error,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 24),
                    if (_errorMessage != null) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.error.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.error),
                        ),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _errorMessage!,
                            style: TextStyle(
                              color: AppTheme.error,
                              fontSize: 14,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                    ],
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 58),
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: _isSubmitting ? null : _submit,
                      child: _isSubmitting
                          ? const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                                SizedBox(width: 12),
                                Text('Creating account…'),
                              ],
                            )
                          : Text(
                              _errorMessage == null
                                  ? 'Create Account'
                                  : 'Try again',
                            ),
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 4,
                      children: [
                        const Text(
                          'Already have an account?',
                          style: TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 14,
                          ),
                        ),
                        TextButton(
                          onPressed: _isSubmitting ? null : widget.onLogin,
                          child: const Text('Log in'),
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
    );
  }
}

class _PolicySection extends StatelessWidget {
  const _PolicySection(this.heading, this.body);
  final String heading;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              heading,
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 5),
          Text(body, style: const TextStyle(height: 1.5)),
        ],
      ),
    );
  }
}

class _RegistrationLayout extends StatelessWidget {
  const _RegistrationLayout({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, viewport) {
        final isDesktop = viewport.maxWidth >= 1000;
        final introduction = _buildTealPanel(
          context,
          isDesktop: isDesktop,
          minHeight: isDesktop ? viewport.maxHeight : 96,
        );

        if (isDesktop) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 5, child: introduction),
              Expanded(
                flex: 7,
                child: SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: viewport.maxHeight),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 40,
                        vertical: 40,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 500),
                          child: Container(
                            padding: const EdgeInsets.all(32),
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.surface,
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant,
                              ),
                            ),
                            child: child,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        }

        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              introduction,
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: viewport.maxWidth < 600 ? 24 : 40,
                  vertical: 40,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 500),
                    child: child,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTealPanel(
    BuildContext context, {
    required bool isDesktop,
    required double minHeight,
  }) {
    final inset = isDesktop ? 48.0 : 24.0;
    final panel = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              inset,
              112,
              inset,
              isDesktop ? 64 : 32,
            ),
            child: SizedBox(
              width: double.infinity,
              child: _buildIntroduction(context, isDesktop),
            ),
          ),
          Positioned(
            top: 24,
            left: inset,
            right: 24,
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => Navigator.of(context).pop(),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, 48),
                  alignment: Alignment.centerLeft,
                  textStyle: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                icon: const Icon(Icons.document_scanner_outlined, size: 30),
                label: const Text('bisayaON'),
              ),
            ),
          ),
        ],
      ),
    );

    return ReaderSurface(
      radius: 0,
      child: isDesktop ? SingleChildScrollView(child: panel) : panel,
    );
  }

  Widget _buildIntroduction(BuildContext context, bool isDesktop) {
    final headingSize = isDesktop
        ? ((MediaQuery.sizeOf(context).width * 9 / 16 - 96) / 10)
              .clamp(42.0, 64.0)
              .toDouble()
        : 32.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'A clearer way\nto read.',
          style: Theme.of(context).textTheme.headlineLarge?.copyWith(
            color: Colors.white,
            fontSize: headingSize,
            fontWeight: FontWeight.w700,
            height: 1.15,
            letterSpacing: -1,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Make everyday signs and documents easier to understand '
          'with bisayaON.',
          style: TextStyle(
            color: Color(0xFFCCFBF1),
            fontSize: isDesktop ? 18 : 16,
            height: 1.7,
          ),
        ),
        if (isDesktop) ...[
          const SizedBox(height: 40),
          _buildFeature(
            isDesktop: isDesktop,
            icon: Icons.add_photo_alternate_outlined,
            title: 'Start with a photo',
            description: 'Upload a clear image of a sign or document.',
          ),
          const SizedBox(height: 24),
          _buildFeature(
            isDesktop: isDesktop,
            icon: Icons.translate,
            title: 'Understand the text',
            description:
                'Review extracted words and translate '
                'between Cebuano and English.',
          ),
          const SizedBox(height: 24),
          _buildFeature(
            isDesktop: isDesktop,
            icon: Icons.volume_up_outlined,
            title: 'Hear it aloud',
            description: 'Listen to the words using text-to-speech.',
          ),
        ],
      ],
    );
  }

  Widget _buildFeature({
    required bool isDesktop,
    required IconData icon,
    required String title,
    required String description,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: EdgeInsets.all(isDesktop ? 14 : 10),
          decoration: BoxDecoration(
            color: const Color(0x26000000),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: Colors.white, size: isDesktop ? 28 : 22),
        ),
        SizedBox(width: isDesktop ? 18 : 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: isDesktop ? 17 : 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                description,
                style: TextStyle(
                  color: Color(0xFFCCFBF1),
                  fontSize: isDesktop ? 16 : 13,
                  height: 1.6,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
