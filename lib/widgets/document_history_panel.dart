import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import 'workspace_ui.dart';

String documentError(Object? error) => error is AuthException
    ? error.message
    : 'The document response could not be read. Please refresh and try again.';

class DocumentHistoryPanel extends StatefulWidget {
  const DocumentHistoryPanel({
    super.key,
    required this.busy,
    required this.onOpen,
    required this.onDelete,
    required this.onScan,
  });
  final bool busy;
  final ValueChanged<OcrDocument> onOpen, onDelete;
  final VoidCallback onScan;

  @override
  State<DocumentHistoryPanel> createState() => _DocumentHistoryPanelState();
}

class _DocumentHistoryPanelState extends State<DocumentHistoryPanel> {
  late Future<List<OcrDocument>> _rows = AuthService.instance.listDocuments();

  void _refresh() =>
      setState(() => _rows = AuthService.instance.listDocuments());

  @override
  Widget build(BuildContext context) => FutureBuilder<List<OcrDocument>>(
    future: _rows,
    builder: (context, snapshot) {
      final waiting = snapshot.connectionState != ConnectionState.done;
      final rows = snapshot.data ?? const <OcrDocument>[];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Your documents',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: 'Refresh history',
                onPressed: widget.busy || waiting ? null : _refresh,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          if (waiting || widget.busy) const LinearProgressIndicator(),
          if (!waiting && snapshot.hasError)
            FeedbackBanner(message: documentError(snapshot.error), error: true)
          else if (!waiting && rows.isEmpty) ...[
            EmptyState(
              icon: Icons.folder_open_outlined,
              title: 'Your scans, all together',
              description: 'Extract text from an image to create your first document. It will appear here for you to revisit.',
              action: FilledButton.icon(
                onPressed: widget.onScan,
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                label: const Text('Choose an image'),
              ),
            ),
          ] else
            for (final row in rows)
              Card(
                margin: const EdgeInsets.only(top: 12),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  leading: Container(
                    width: 42,
                    height: 48,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      row.imageStored
                          ? Icons.image_outlined
                          : Icons.description_outlined,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  title: Text(
                    row.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          row.editedText.isEmpty
                              ? 'No extracted text'
                              : row.editedText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 10,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            StatusPill(
                              row.scanTypeLabel,
                              positive: row.scanType != null,
                            ),
                            StatusPill(
                              row.imageStored ? 'Image saved' : 'Text only',
                              positive: row.imageStored,
                            ),
                            Text(
                              MaterialLocalizations.of(context)
                                  .formatMediumDate(row.createdAt.toLocal()),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  onTap: widget.busy ? null : () => widget.onOpen(row),
                  trailing: IconButton(
                    tooltip: 'Delete ${row.title}',
                    icon: const Icon(Icons.delete_outline, size: 20),
                    onPressed: widget.busy ? null : () => widget.onDelete(row),
                  ),
                ),
              ),
        ],
      );
    },
  );
}

// Load only the opened record's original, using the authenticated image endpoint.
class StoredDocumentImage extends StatefulWidget {
  const StoredDocumentImage({super.key, required this.id});
  final int id;
  @override
  State<StoredDocumentImage> createState() => _StoredDocumentImageState();
}

class _StoredDocumentImageState extends State<StoredDocumentImage> {
  late Future<Uint8List> _image = AuthService.instance.readDocumentImage(
    widget.id,
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _image,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator(
          semanticsLabel: 'Loading original image',
        );
      }
      if (snapshot.hasError) {
        return Column(
          children: [
            FeedbackBanner(message: documentError(snapshot.error), error: true),
            TextButton(
              onPressed: () => setState(
                () =>
                    _image = AuthService.instance.readDocumentImage(widget.id),
              ),
              child: const Text('Retry image'),
            ),
          ],
        );
      }
      return SizedBox(
        height: 340,
        child: InteractiveViewer(
          minScale: 1,
          maxScale: 6,
          child: Image.memory(
            snapshot.data!,
            fit: BoxFit.contain,
            errorBuilder: (_, error, stack) => const Center(
              child: Text('The saved image could not be displayed.'),
            ),
          ),
        ),
      );
    },
  );
}
