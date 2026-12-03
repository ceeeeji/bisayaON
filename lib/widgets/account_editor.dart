import 'package:flutter/material.dart';

import '../services/auth_service.dart';

class AccountEditor extends StatefulWidget {
  const AccountEditor({super.key, required this.user});
  final AuthUser user;

  @override
  State<AccountEditor> createState() => _AccountEditorState();
}

class _AccountEditorState extends State<AccountEditor> {
  final _passwordForm = GlobalKey<FormState>();
  final _currentPassword = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmPassword = TextEditingController();
  final _deletePassword = TextEditingController();
  bool _savingPassword = false;
  bool _deletingAccount = false;
  bool _showPasswords = false;
  String? _passwordMessage;
  String? _deleteMessage;
  bool _passwordFailed = false;

  @override
  void dispose() {
    _currentPassword.dispose();
    _newPassword.dispose();
    _confirmPassword.dispose();
    _deletePassword.dispose();
    super.dispose();
  }

  Future<void> _deleteAccount() async {
    if (_deletingAccount) return;
    _deletePassword.clear();
    var showPassword = false;
    final password = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Delete your account?'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'This permanently removes your account, scan history, saved translations, and stored images. This cannot be undone.',
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: _deletePassword,
                  obscureText: !showPassword,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (_) => refresh(() {}),
                  decoration: InputDecoration(
                    labelText: 'Current password',
                    suffixIcon: IconButton(
                      tooltip: showPassword ? 'Hide password' : 'Show password',
                      onPressed: () => refresh(
                        () => showPassword = !showPassword,
                      ),
                      icon: Icon(
                        showPassword
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialogContext).colorScheme.error,
                foregroundColor: Theme.of(dialogContext).colorScheme.onError,
              ),
              onPressed: _deletePassword.text.isEmpty
                  ? null
                  : () => Navigator.pop(dialogContext, _deletePassword.text),
              child: const Text('Delete account'),
            ),
          ],
        ),
      ),
    );
    _deletePassword.clear();
    if (!mounted || password == null) return;
    setState(() {
      _deletingAccount = true;
      _deleteMessage = null;
    });
    try {
      await AuthService.instance.deleteOwnAccount(password);
    } on AuthException catch (error) {
      if (mounted) setState(() => _deleteMessage = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _deleteMessage =
            'Could not delete your account. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _deletingAccount = false);
    }
  }

  Future<void> _savePassword() async {
    if (_savingPassword || !_passwordForm.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _savingPassword = true;
      _passwordMessage = null;
    });
    try {
      await AuthService.instance.changePassword(
        currentPassword: _currentPassword.text,
        newPassword: _newPassword.text,
      );
      if (!mounted) return;
      // Reset validation and discard all password text after a successful update.
      _passwordForm.currentState!.reset();
      _currentPassword.clear();
      _newPassword.clear();
      _confirmPassword.clear();
      setState(() {
        _showPasswords = false;
        _passwordFailed = false;
        _passwordMessage =
            'Password updated. Use your new password the next time you log in.';
      });
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() {
        _passwordFailed = true;
        _passwordMessage = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _passwordFailed = true;
        _passwordMessage = 'Could not update your password. Please try again.';
      });
    } finally {
      if (mounted) setState(() => _savingPassword = false);
    }
  }

  Widget _message(String? message, bool failed) {
    if (message == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: (failed ? scheme.error : scheme.primary).withValues(
              alpha: .08,
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(
                failed ? Icons.error_outline : Icons.check_circle_outline,
                color: failed ? scheme.error : scheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(color: scheme.onSurface, height: 1.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _panel({
    required IconData icon,
    required String title,
    required String description,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      elevation: 0,
      shadowColor: Colors.black.withValues(alpha: .12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.all(
          MediaQuery.sizeOf(context).width < 600 ? 20 : 28,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: theme.colorScheme.primary, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              description,
              style: TextStyle(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 22),
            child,
          ],
        ),
      ),
    );
  }

  Widget _passwordField(
    TextEditingController controller,
    String label,
    String? Function(String?) validator, {
    bool current = false,
  }) {
    return TextFormField(
      controller: controller,
      enabled: !_savingPassword,
      obscureText: !_showPasswords,
      autocorrect: false,
      enableSuggestions: false,
      autofillHints: [
        current ? AutofillHints.password : AutofillHints.newPassword,
      ],
      maxLength: 128,
      decoration: InputDecoration(labelText: label, counterText: ''),
      validator: validator,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _panel(
          icon: Icons.person_outline_rounded,
          title: 'Profile details',
          description: 'Your username and email identify this account.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: ValueKey('username:${widget.user.username}'),
                initialValue: widget.user.username,
                readOnly: true,
                decoration: const InputDecoration(
                  labelText: 'Username',
                  suffixIcon: Icon(Icons.lock_outline_rounded),
                ),
              ),
              const SizedBox(height: 18),
              TextFormField(
                key: ValueKey('email:${widget.user.email}'),
                initialValue: widget.user.email,
                readOnly: true,
                decoration: const InputDecoration(
                  labelText: 'Email',
                  suffixIcon: Icon(Icons.lock_outline_rounded),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        _panel(
          icon: Icons.lock_outline_rounded,
          title: 'Change password',
          description: 'Enter your current password to set a new one.',
          child: Form(
            key: _passwordForm,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _passwordField(
                  _currentPassword,
                  'Current password',
                  (value) => value == null || value.isEmpty
                      ? 'Enter your current password.'
                      : null,
                  current: true,
                ),
                const SizedBox(height: 18),
                _passwordField(_newPassword, 'New password', (value) {
                  if (value == null || value.length < 8 || value.length > 128)
                    return 'Use 8–128 characters.';
                  if (value == _currentPassword.text)
                    return 'Choose a different new password.';
                  return null;
                }),
                const SizedBox(height: 18),
                _passwordField(
                  _confirmPassword,
                  'Confirm new password',
                  (value) => value != _newPassword.text
                      ? 'The passwords do not match.'
                      : null,
                ),
                const SizedBox(height: 6),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Show passwords'),
                  value: _showPasswords,
                  onChanged: _savingPassword
                      ? null
                      : (value) =>
                            setState(() => _showPasswords = value ?? false),
                ),
                _message(_passwordMessage, _passwordFailed),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: _savingPassword ? null : _savePassword,
                    child: Text(
                      _savingPassword ? 'Updating…' : 'Update password',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (widget.user.role == 'user') ...[
          const SizedBox(height: 24),
          _panel(
            icon: Icons.person_remove_outlined,
            title: 'Delete account',
            description: 'Permanently delete your account and its saved content.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _message(_deleteMessage, true),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: _deletingAccount ? null : _deleteAccount,
                    icon: const Icon(Icons.delete_outline),
                    label: Text(
                      _deletingAccount ? 'Deleting…' : 'Delete my account',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
