import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import 'workspace_ui.dart';

class TranslationHistoryDialog extends StatefulWidget {
  const TranslationHistoryDialog({super.key});
  @override
  State<TranslationHistoryDialog> createState() =>
      _TranslationHistoryDialogState();
}

class _TranslationHistoryDialogState extends State<TranslationHistoryDialog> {
  static const _limit = 25;
  int _offset = 0;
  bool _busy = true;
  String? _error;
  List<SavedTranslation> _rows = [];
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final rows = await AuthService.instance.savedTranslations(
        offset: _offset,
        limit: _limit,
      );
      if (mounted) setState(() => _rows = rows);
    } catch (e) {
      if (mounted)
        setState(
          () => _error = e is AuthException
              ? e.message
              : 'Could not load saved translations.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(SavedTranslation row) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete saved translation?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AuthService.instance.deleteSavedTranslation(row.id);
      if (!mounted) return;
      if (_rows.length == 1 && _offset > 0) _offset -= _limit;
      await _load();
    } catch (e) {
      if (mounted)
        setState(() {
          _busy = false;
          _error = e is AuthException
              ? e.message
              : 'Could not delete translation.';
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 760,
        height: (MediaQuery.sizeOf(context).height * .8).clamp(280.0, 680.0),
        child: Padding(
          padding: EdgeInsets.all(
            MediaQuery.sizeOf(context).width < 600 ? 20 : 28,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Saved translations',
                      style: theme.textTheme.headlineSmall,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Return to the words you chose to keep.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) FeedbackBanner(message: _error!, error: true),
              Expanded(
                child: !_busy && _rows.isEmpty && _error == null
                    ? const EmptyState(
                        icon: Icons.bookmarks_outlined,
                        title: 'No saved translations yet',
                        description: 'Turn on “Save this translation” before translating to keep it here.',
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(top: 12),
                        itemCount: _rows.length,
                        itemBuilder: (ctx, i) {
                          final row = _rows[i];
                          final result = row.result;
                          return Card(
                            clipBehavior: Clip.antiAlias,
                            child: ExpansionTile(
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 10,
                              ),
                              shape: const Border(),
                              collapsedShape: const Border(),
                              leading: Icon(
                                Icons.translate,
                                color: theme.colorScheme.primary,
                              ),
                              title: Text(
                                result.originalText,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium,
                              ),
                              subtitle: Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  '${result.sourceLanguage == 'ceb' ? 'Cebuano' : 'English'} to ${result.targetLanguage == 'ceb' ? 'Cebuano' : 'English'} · ${MaterialLocalizations.of(context).formatMediumDate(row.createdAt)}',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    0,
                                    20,
                                    20,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      const Divider(),
                                      const SizedBox(height: 12),
                                      Text(
                                        'Original text',
                                        style: theme.textTheme.labelLarge
                                            ?.copyWith(
                                              color: theme
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                      ),
                                      const SizedBox(height: 8),
                                      SelectableText(result.originalText),
                                      const SizedBox(height: 20),
                                      Text(
                                        'Translation',
                                        style: theme.textTheme.labelLarge
                                            ?.copyWith(
                                              color: theme.colorScheme.primary,
                                            ),
                                      ),
                                      const SizedBox(height: 8),
                                      SelectableText(result.translatedText),
                                      const SizedBox(height: 16),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: TextButton.icon(
                                          onPressed: _busy
                                              ? null
                                              : () => _remove(row),
                                          style: TextButton.styleFrom(
                                            foregroundColor:
                                                theme.colorScheme.error,
                                          ),
                                          icon: const Icon(
                                            Icons.delete_outline,
                                            size: 18,
                                          ),
                                          label: const Text('Delete'),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
              const Divider(),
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
                    style: theme.textTheme.bodySmall,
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
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _busy ? null : _load,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Refresh'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
