import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import 'speech_audio_player.dart';
import 'workspace_ui.dart';

/// Saved translations for the current account, optionally linked to one scan.
class SavedTranslationsPanel extends StatefulWidget {
  const SavedTranslationsPanel({super.key, this.documentId});
  final int? documentId;

  @override
  State<SavedTranslationsPanel> createState() => _SavedTranslationsPanelState();
}

class _SavedTranslationsPanelState extends State<SavedTranslationsPanel> {
  static const _limit = 25;
  int _offset = 0;
  late Future<List<SavedTranslation>> _rows = _request();
  String? _error;
  bool _deleting = false, _generating = false;
  int? _playingId;
  Uint8List? _audio;

  Future<List<SavedTranslation>> _request() => widget.documentId == null
      ? AuthService.instance.savedTranslations(offset: _offset, limit: _limit)
      : AuthService.instance.savedTranslationsForDocument(widget.documentId!);

  void _refresh() => setState(() {
    _error = null;
    _rows = _request();
  });

  @override
  void didUpdateWidget(covariant SavedTranslationsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.documentId != widget.documentId) {
      _offset = 0;
      _playingId = null;
      _audio = null;
      _refresh();
    }
  }

  Future<void> _delete(SavedTranslation row) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Delete saved translation?'),
        content: const Text(
          'This removes the saved translation from your history.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      await AuthService.instance.deleteSavedTranslation(row.id);
      if (!mounted) return;
      if (_playingId == row.id) {
        _playingId = null;
        _audio = null;
      }
      _refresh();
    } on AuthException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _listen(SavedTranslation row) async {
    if (_generating) return;
    setState(() {
      _generating = true;
      _playingId = row.id;
      _audio = null;
      _error = null;
    });
    try {
      final bytes = await AuthService.instance.generateSpeech(
        row.result.translatedText,
      );
      if (mounted && _playingId == row.id) setState(() => _audio = bytes);
    } on AuthException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<List<SavedTranslation>>(
      future: _rows,
      builder: (context, snapshot) {
        final waiting = snapshot.connectionState != ConnectionState.done;
        final rows = snapshot.data ?? const <SavedTranslation>[];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.documentId == null
                        ? 'Saved translations'
                        : 'Translations for this document',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh translations',
                  onPressed: waiting || _deleting ? null : _refresh,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            if (waiting || _deleting) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: FeedbackBanner(message: _error!, error: true),
              ),
            if (!waiting && snapshot.hasError)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: FeedbackBanner(
                  message: snapshot.error is AuthException
                      ? (snapshot.error as AuthException).message
                      : 'Could not load saved translations.',
                  error: true,
                ),
              ),
            if (!waiting && !snapshot.hasError && rows.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  widget.documentId == null
                      ? 'No saved translations yet. Save one from Translation or a scanned document.'
                      : 'No translations saved for this document yet. Translate below to save one here.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final row in rows)
              Card(
                margin: const EdgeInsets.only(top: 12),
                child: ExpansionTile(
                  key: ValueKey(row.id),
                  leading: Icon(
                    Icons.translate,
                    color: theme.colorScheme.primary,
                  ),
                  title: Text(
                    row.result.originalText,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${row.result.sourceLanguage == 'ceb' ? 'Cebuano' : 'English'} to '
                    '${row.result.targetLanguage == 'ceb' ? 'Cebuano' : 'English'} · '
                    '${MaterialLocalizations.of(context).formatMediumDate(row.createdAt)}',
                    style: theme.textTheme.bodySmall,
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Divider(),
                          Text(
                            'Original text',
                            style: theme.textTheme.labelLarge,
                          ),
                          const SizedBox(height: 8),
                          SelectableText(row.result.originalText),
                          const SizedBox(height: 18),
                          Text(
                            'Translation',
                            style: theme.textTheme.labelLarge,
                          ),
                          const SizedBox(height: 8),
                          SelectableText(row.result.translatedText),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 8,
                            children: [
                              if (row.result.targetLanguage == 'ceb')
                                OutlinedButton.icon(
                                  onPressed: _generating
                                      ? null
                                      : () => _listen(row),
                                  icon: const Icon(Icons.volume_up_outlined),
                                  label: const Text('Listen in Cebuano'),
                                ),
                              TextButton.icon(
                                onPressed: _deleting
                                    ? null
                                    : () => _delete(row),
                                icon: const Icon(Icons.delete_outline),
                                label: const Text('Delete'),
                              ),
                            ],
                          ),
                          if (_playingId == row.id && _audio != null) ...[
                            const SizedBox(height: 12),
                            SpeechAudioPlayer(bytes: _audio!),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            if (widget.documentId == null &&
                !waiting &&
                !snapshot.hasError) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: _offset == 0
                        ? null
                        : () {
                            _offset -= _limit;
                            _refresh();
                          },
                    child: const Text('Previous'),
                  ),
                  Text(
                    'Page ${_offset ~/ _limit + 1}',
                    style: theme.textTheme.bodySmall,
                  ),
                  TextButton(
                    onPressed: rows.length < _limit
                        ? null
                        : () {
                            _offset += _limit;
                            _refresh();
                          },
                    child: const Text('Next'),
                  ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}
