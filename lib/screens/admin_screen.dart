import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../widgets/account_editor.dart';
import '../widgets/workspace_ui.dart';
import '../widgets/reader_surface.dart';

class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key, required this.user, required this.onLogout});
  final AuthUser user;
  final VoidCallback onLogout;
  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  int _section = 0;
  bool _dark = false, _saving = false;
  String? _message;
  bool _prefsReady = false;
  final _titles = const [
    'User Management',
    'Activity Logs',
    'Account',
    'Settings',
  ];
  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    try {
      final prefs = await AuthService.instance.getPreferences();
      if (mounted)
        setState(() {
          _dark = prefs.darkMode;
          _prefsReady = true;
          _message = null;
        });
    } catch (e) {
      if (mounted) setState(() => _message = _errorText(e));
    }
  }

  Future<void> _setDark(bool value) async {
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      final prefs = await AuthService.instance.updatePreferences({
        'dark_mode': value,
      });
      if (mounted)
        setState(() {
          _dark = prefs.darkMode;
          _message = 'Appearance saved.';
        });
    } catch (e) {
      if (mounted) setState(() => _message = _errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = _dark ? AppTheme.darkTheme : AppTheme.lightTheme;
    return Theme(
      data: theme,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 1000;
          final sections = <Widget>[
            const _AdminRecords(logs: false),
            const _AdminRecords(logs: true),
            ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 900),
                    child: AccountEditor(user: widget.user),
                  ),
                ),
              ],
            ),
            ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 900),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Appearance',
                              style: theme.textTheme.titleLarge,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Choose the look of your workspace. Your preference is saved to your account.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 20),
                            Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              children: [
                                for (final dark in [false, true])
                                  ChoiceChip(
                                    avatar: Icon(
                                      dark
                                          ? Icons.dark_mode_outlined
                                          : Icons.light_mode_outlined,
                                      size: 18,
                                    ),
                                    label: Text(dark ? 'Dark' : 'Light'),
                                    selected: _dark == dark,
                                    onSelected: _saving || !_prefsReady
                                        ? null
                                        : (_) => _setDark(dark),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Dark mode'),
                              value: _dark,
                              onChanged: _saving || !_prefsReady
                                  ? null
                                  : _setDark,
                            ),
                            if (_saving) const LinearProgressIndicator(),
                            if (_message != null)
                              FeedbackBanner(
                                message: _message!,
                                error: _message != 'Appearance saved.',
                              ),
                            if (!_prefsReady)
                              TextButton(
                                onPressed: _loadPreferences,
                                child: const Text('Retry preferences'),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ];
          final icons = [
            Icons.people_outline,
            Icons.receipt_long_outlined,
            Icons.person_outline,
            Icons.settings_outlined,
          ];
          final descriptions = [
            'Manage account access and review verification status.',
            'Search account and security events.',
            'Your account details and password.',
            'Make your administration workspace feel right for you.',
          ];
          final sidebar = Material(
            color: theme.colorScheme.surface,
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(24, 30, 24, 12),
                    child: BrandMark(),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 30),
                    child: Text(
                      'Administration',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  for (var i = 0; i < 2; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: ListTile(
                        selected: _section == i,
                        leading: Icon(icons[i]),
                        title: Text(
                          _titles[i],
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onTap: () => setState(() => _section = i),
                      ),
                    ),
                  const Spacer(),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 24),
                    child: Divider(),
                  ),
                  for (var i = 2; i < 4; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 2,
                      ),
                      child: ListTile(
                        selected: _section == i,
                        leading: Icon(icons[i]),
                        title: Text(_titles[i]),
                        onTap: () => setState(() => _section = i),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: theme.colorScheme.secondaryContainer,
                          child: Icon(
                            Icons.shield_outlined,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            widget.user.username,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Log out',
                          onPressed: widget.onLogout,
                          icon: const Icon(Icons.logout, size: 20),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
          return Scaffold(
            appBar: wide
                ? null
                : AppBar(
                    automaticallyImplyLeading: false,
                    title: const BrandMark(compact: true),
                    actions: [
                      IconButton(
                        tooltip: 'Log out',
                        onPressed: widget.onLogout,
                        icon: const Icon(Icons.logout),
                      ),
                    ],
                  ),
            body: Row(
              children: [
                if (wide) ...[
                  SizedBox(width: 254, child: sidebar),
                  const VerticalDivider(width: 1),
                ],
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1500),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              wide ? 32 : 20,
                              wide ? 36 : 24,
                              wide ? 32 : 20,
                              8,
                            ),
                            child: PageIntro(
                              title: _titles[_section],
                              description: descriptions[_section],
                              icon: icons[_section],
                            ),
                          ),
                          Expanded(
                            child: TweenAnimationBuilder<double>(
                              key: ValueKey(_section),
                              tween: Tween(begin: 0, end: 1),
                              duration: readerMotion(context),
                              builder: (_, value, child) =>
                                  Opacity(opacity: value, child: child),
                              child: sections[_section],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            bottomNavigationBar: wide
                ? null
                : NavigationBar(
                    selectedIndex: _section,
                    onDestinationSelected: (i) => setState(() => _section = i),
                    destinations: const [
                      NavigationDestination(
                        icon: Icon(Icons.people_outline),
                        label: 'Users',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.receipt_long_outlined),
                        label: 'Logs',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.person_outline),
                        label: 'Account',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.settings_outlined),
                        label: 'Settings',
                      ),
                    ],
                  ),
          );
        },
      ),
    );
  }
}

String _errorText(Object e) => e is AuthException
    ? e.message
    : 'Could not complete the request. Please try again.';
String _date(BuildContext context, dynamic raw) {
  final date = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
  if (date == null) return 'Not yet';
  final local = MaterialLocalizations.of(context);
  return '${local.formatMediumDate(date)} · ${local.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
}

String _event(dynamic raw) => raw.toString().replaceAll('_', ' ');

class _AdminRecords extends StatefulWidget {
  const _AdminRecords({required this.logs});
  final bool logs;
  @override
  State<_AdminRecords> createState() => _AdminRecordsState();
}

class _AdminRecordsState extends State<_AdminRecords> {
  final _search = TextEditingController();
  static const _limit = 50;
  int _offset = 0;
  String _active = '', _verified = '', _status = '', _type = '';
  DateTimeRange? _range;
  bool _busy = true;
  String? _error;
  List<Map<String, dynamic>> _rows = [];
  static const _events = [
    'registration',
    'login',
    'email_verification',
    'login_otp_verification',
    'password_reset',
    'password_change',
    'account_activation',
    'account_deactivation',
    'account_status_change',
    'account_deletion',
  ];
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool reset = false}) async {
    setState(() {
      if (reset) _offset = 0;
      _busy = true;
      _error = null;
    });
    final query = <String, String>{
      'offset': '$_offset',
      'limit': '$_limit',
      'search': _search.text.trim(),
    };
    if (widget.logs) {
      if (_status.isNotEmpty) query['status'] = _status;
      if (_type.isNotEmpty) query['activity_type'] = _type;
      if (_range != null) {
        query['start'] = _range!.start.toUtc().toIso8601String();
        final end = _range!.end;
        query['end'] = DateTime(
          end.year,
          end.month,
          end.day + 1,
        ).toUtc().toIso8601String();
      }
    } else {
      if (_active.isNotEmpty) query['active'] = _active;
      if (_verified.isNotEmpty) query['verified'] = _verified;
    }
    try {
      final result = widget.logs
          ? await AuthService.instance.adminLogs(query)
          : await AuthService.instance.adminUsers(query);
      if (mounted) setState(() => _rows = result);
    } catch (e) {
      if (mounted)
        setState(() {
          _error = _errorText(e);
          _rows = [];
        });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeStatus(Map<String, dynamic> row) async {
    final active = row['is_active'] == true;
    final verb = active ? 'Deactivate' : 'Reactivate';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$verb account?'),
        content: Text(
          '$verb ${row['username']}? ${active ? 'The user will no longer be able to access their account.' : 'The user can sign in again after any required verification.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(verb),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AuthService.instance.adminSetActive(row['id'] as int, !active);
      if (mounted) await _load();
    } catch (e) {
      if (mounted)
        setState(() {
          _error = _errorText(e);
          _busy = false;
        });
    }
  }

  Future<void> _deleteUser(Map<String, dynamic> row) async {
    var acknowledged = false;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => AlertDialog(
          title: const Text('Delete account permanently?'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Delete ${row['username']} and their saved scans and translations? This cannot be undone.',
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: acknowledged,
                  onChanged: (value) =>
                      refresh(() => acknowledged = value ?? false),
                  title: const Text('I understand this is permanent'),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              onPressed: acknowledged ? () => Navigator.pop(ctx, true) : null,
              child: const Text('Delete account'),
            ),
          ],
        ),
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AuthService.instance.adminDeleteUser(row['id'] as int);
      if (mounted) await _load(reset: true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = _errorText(e);
          _busy = false;
        });
      }
    }
  }

  Future<void> _pickDates() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1),
      initialDateRange: _range,
    );
    if (picked != null && mounted) {
      setState(() => _range = picked);
      _load(reset: true);
    }
  }

  Widget _filter(
    String label,
    String value,
    Map<String, String> options,
    ValueChanged<String> change,
    double width,
  ) => SizedBox(
    width: width,
    child: DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: options.entries
          .map(
            (e) => DropdownMenuItem(
              value: e.key,
              child: Text(e.value, overflow: TextOverflow.ellipsis),
            ),
          )
          .toList(),
      onChanged: _busy
          ? null
          : (v) {
              if (v != null) {
                setState(() => change(v));
                _load(reset: true);
              }
            },
    ),
  );

  Widget _userCard(Map<String, dynamic> row) {
    final active = row['is_active'] == true;
    final admin = row['role'] == 'admin';
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  backgroundColor: theme.colorScheme.secondaryContainer,
                  child: Icon(
                    admin ? Icons.shield_outlined : Icons.person_outline,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${row['username']}',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${row['email']}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                StatusPill(admin ? 'Administrator' : 'User', positive: admin),
                StatusPill(active ? 'Active' : 'Inactive', positive: active),
                StatusPill(
                  row['email_verified_at'] == null
                      ? 'Unverified email'
                      : 'Verified email',
                  positive: row['email_verified_at'] != null,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 24,
              runSpacing: 6,
              children: [
                Text(
                  'Registered  ${_date(context, row['created_at'])}',
                  style: theme.textTheme.bodySmall,
                ),
                Text(
                  'Last login  ${_date(context, row['last_login_at'])}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            if (!admin) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _changeStatus(row),
                      icon: Icon(
                        active
                            ? Icons.person_off_outlined
                            : Icons.person_add_alt_outlined,
                        size: 18,
                      ),
                      label: Text(active ? 'Deactivate' : 'Reactivate'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _deleteUser(row),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: theme.colorScheme.error,
                      ),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('Delete'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _logCard(Map<String, dynamic> row) {
    final theme = Theme.of(context);
    final success = row['status'] == 'success';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color:
                        (success
                                ? theme.colorScheme.primary
                                : theme.colorScheme.error)
                            .withValues(alpha: .08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    success ? Icons.check_circle_outline : Icons.error_outline,
                    color: success
                        ? theme.colorScheme.primary
                        : theme.colorScheme.error,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _event(row['activity_type']),
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _date(context, row['created_at']),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                StatusPill(success ? 'Success' : 'Failed', positive: success),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 24,
              runSpacing: 6,
              children: [
                Text(
                  'Actor  ${row['actor_username'] ?? 'Unknown'}',
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  'Target  ${row['target_username'] ?? '—'}',
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
            if (row['description'] != null) ...[
              const SizedBox(height: 8),
              Text('${row['description']}', style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final narrow = constraints.maxWidth < 650;
      final inset = narrow ? 20.0 : 32.0;
      final filterWidth = narrow
          ? constraints.maxWidth - inset * 2 - 40
          : 205.0;
      return ListView(
        padding: EdgeInsets.fromLTRB(inset, 20, inset, 24),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    widget.logs
                        ? 'Account and security activity'
                        : 'Registered accounts',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    widget.logs
                        ? 'Search events by account, type, result, or date.'
                        : 'Manage access for regular users. Administrator accounts are protected.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 12,
                    runSpacing: 16,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: narrow ? filterWidth : 310,
                        child: TextField(
                          controller: _search,
                          readOnly: _busy,
                          maxLength: 254,
                          decoration: InputDecoration(
                            counterText: '',
                            labelText: widget.logs
                                ? 'Search user or activity'
                                : 'Search username or email',
                            prefixIcon: const Icon(Icons.search),
                          ),
                          onSubmitted: (_) {
                            if (!_busy) _load(reset: true);
                          },
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: _busy ? null : () => _load(reset: true),
                        icon: const Icon(Icons.search, size: 18),
                        label: const Text('Search'),
                      ),
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: _busy ? null : () => _load(),
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 12,
                    runSpacing: 16,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (widget.logs) ...[
                        _filter(
                          'Event',
                          _type,
                          {
                            '': 'All events',
                            for (final e in _events) e: _event(e),
                          },
                          (v) => _type = v,
                          filterWidth,
                        ),
                        _filter(
                          'Result',
                          _status,
                          {
                            '': 'All results',
                            'success': 'Success',
                            'failed': 'Failed',
                          },
                          (v) => _status = v,
                          filterWidth,
                        ),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _pickDates,
                          icon: const Icon(Icons.date_range, size: 18),
                          label: Text(
                            _range == null
                                ? 'Date range'
                                : '${_range!.start.toString().split(' ').first} – ${_range!.end.toString().split(' ').first}',
                          ),
                        ),
                        if (_range != null)
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () {
                                    setState(() => _range = null);
                                    _load(reset: true);
                                  },
                            child: const Text('Clear dates'),
                          ),
                      ] else ...[
                        _filter(
                          'Account status',
                          _active,
                          {
                            '': 'All accounts',
                            'true': 'Active',
                            'false': 'Inactive',
                          },
                          (v) => _active = v,
                          filterWidth,
                        ),
                        _filter(
                          'Verification',
                          _verified,
                          {
                            '': 'All accounts',
                            'true': 'Verified',
                            'false': 'Unverified',
                          },
                          (v) => _verified = v,
                          filterWidth,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: LinearProgressIndicator(),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: FeedbackBanner(message: _error!, error: true),
            ),
          if (!_busy && _rows.isEmpty && _error == null)
            EmptyState(
              icon: widget.logs
                  ? Icons.receipt_long_outlined
                  : Icons.person_search_outlined,
              title: 'No matching records',
              description: 'Try another search or adjust your filters.',
            ),
          for (final row in _rows) widget.logs ? _logCard(row) : _userCard(row),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: _busy || _offset == 0
                    ? null
                    : () {
                        _offset -= _limit;
                        _load();
                      },
                child: const Text('Previous'),
              ),
              Text(
                'Page ${_offset ~/ _limit + 1}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              TextButton(
                onPressed: _busy || _rows.length < _limit
                    ? null
                    : () {
                        _offset += _limit;
                        _load();
                      },
                child: const Text('Next'),
              ),
            ],
          ),
        ],
      );
    },
  );
}
