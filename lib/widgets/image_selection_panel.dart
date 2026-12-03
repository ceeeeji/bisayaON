import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';

import '../platform/scan_camera.dart';
import 'scan_crop_dialog.dart';

class SelectedScanImage {
  const SelectedScanImage({required this.name, required this.bytes});
  final String name;
  final Uint8List bytes;
}

class ImageSelectionPanel extends StatefulWidget {
  const ImageSelectionPanel({
    super.key,
    required this.value,
    required this.onChanged,
    required this.locked,
    required this.onExtract,
    required this.extracting,
    this.scanTypeSelector,
  });
  final bool locked, extracting;
  final VoidCallback? onExtract;
  final SelectedScanImage? value;
  final ValueChanged<SelectedScanImage?> onChanged;
  final Widget? scanTypeSelector;

  @override
  State<ImageSelectionPanel> createState() => _ImageSelectionPanelState();
}

class _ImageSelectionPanelState extends State<ImageSelectionPanel> {
  static const _maxBytes = 10 * 1024 * 1024;
  static const _types = XTypeGroup(
    label: 'Images',
    extensions: ['jpg', 'jpeg', 'png', 'webp'],
    mimeTypes: ['image/jpeg', 'image/png', 'image/webp'],
    uniformTypeIdentifiers: [
      'public.jpeg',
      'public.png',
      'org.webmproject.webp',
    ],
  );
  bool _busy = false;
  bool _dragging = false;
  String? _error;

  Future<void> _takePhoto() async {
    if (_busy || widget.locked) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await captureScanPhoto();
      if (bytes != null && mounted) {
        await _readBytes(
          'photo_${DateTime.now().millisecondsSinceEpoch}.jpg',
          bytes,
        );
      }
    } on PlatformException catch (error) {
      if (mounted)
        setState(
          () => _error = switch (error.code) {
            'camera_denied' => 'Camera access was denied. Allow it in device settings or upload an image.',
            'camera_unavailable' =>
              'Camera is unavailable. You can upload an image instead.',
            'image_too_large' =>
              'This photo is too large. Choose a smaller image.',
            _ => 'Could not take a photo. Please try again.',
          },
        );
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted)
        setState(() => _error = 'Could not take a photo. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choose() async {
    if (_busy || widget.locked) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await openFile(acceptedTypeGroups: [_types]);
      if (file != null && mounted) await _read(file);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error, stackTrace) {
      debugPrint('Image selection failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        setState(
          () => _error =
              'Could not open this image. Try another JPG, PNG or WebP file.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _drop(List<XFile> files) async {
    if (_busy || widget.locked) return;
    setState(() {
      _dragging = false;
      _error = null;
    });
    if (files.length != 1) {
      setState(() => _error = 'Drop one image at a time.');
      return;
    }
    setState(() => _busy = true);
    try {
      await _read(files.single);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error, stackTrace) {
      debugPrint('Image drop failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        setState(
          () => _error =
              'Could not read this image. Try another JPG, PNG or WebP file.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _hasImageSignature(Uint8List bytes) {
    if (bytes.length < 12) return false;
    final png =
        bytes[0] == 137 &&
        bytes[1] == 80 &&
        bytes[2] == 78 &&
        bytes[3] == 71 &&
        bytes[4] == 13 &&
        bytes[5] == 10 &&
        bytes[6] == 26 &&
        bytes[7] == 10;
    final jpeg = bytes[0] == 255 && bytes[1] == 216 && bytes[2] == 255;
    final webp =
        String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
        String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP';
    return png || jpeg || webp;
  }

  Future<void> _read(XFile file) async {
    final extension = file.name.split('.').last.toLowerCase();
    if (!['jpg', 'jpeg', 'png', 'webp'].contains(extension)) {
      throw const FormatException('Choose a JPG, PNG or WebP image.');
    }
    if (await file.length() > _maxBytes) {
      throw const FormatException('Choose an image smaller than 10 MB.');
    }
    final bytes = await file.readAsBytes();
    await _readBytes(file.name, bytes);
  }

  Future<void> _readBytes(String name, Uint8List bytes) async {
    if (bytes.length > _maxBytes) {
      throw const FormatException('Choose an image smaller than 10 MB.');
    }
    if (bytes.isEmpty || !_hasImageSignature(bytes)) {
      throw const FormatException(
        'This image could not be opened. Choose a JPG, PNG or WebP image.',
      );
    }
    ui.Codec? codec;
    ui.Image? decodedImage;
    try {
      // Flutter Web cannot read width/height from an encoded ImageDescriptor.
      // Decode through the supported codec API, then inspect the actual image.
      try {
        codec = await ui.instantiateImageCodec(bytes);
      } catch (_) {
        throw const FormatException(
          'This image appears damaged. Try another image.',
        );
      }
      final frame = await codec.getNextFrame();
      decodedImage = frame.image;
      if (decodedImage.width <= 0 ||
          decodedImage.height <= 0 ||
          decodedImage.width * decodedImage.height > 40000000) {
        throw const FormatException(
          'Choose an image with fewer than 40 million pixels.',
        );
      }
    } finally {
      decodedImage?.dispose();
      codec?.dispose();
    }
    if (!mounted || widget.locked) return;
    widget.onChanged(SelectedScanImage(name: name, bytes: bytes));
  }

  Future<void> _inspect(SelectedScanImage image) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final width = MediaQuery.sizeOf(dialogContext).width;
        return Dialog(
          clipBehavior: Clip.antiAlias,
          insetPadding: EdgeInsets.all(width < 600 ? 12 : 40),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 760),
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.zoom_in),
                  title: Text(
                    image.name,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                  subtitle: const Text('Scroll or pinch to zoom. Drag to pan.'),
                  trailing: IconButton(
                    tooltip: 'Close image',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(dialogContext),
                  ),
                ),
                Expanded(
                  child: SizedBox.expand(
                    child: ColoredBox(
                      color: const Color(0xFF142923),
                      child: InteractiveViewer(
                        minScale: 1,
                        maxScale: 6,
                        child: Image.memory(image.bytes, fit: BoxFit.contain),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected = widget.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.add_photo_alternate_outlined,
                color: scheme.primary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Your image',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (widget.scanTypeSelector != null) ...[
          widget.scanTypeSelector!,
          const SizedBox(height: 16),
        ],
        const SizedBox(height: 8),
        DropTarget(
          enable: !_busy && !widget.locked,
          onDragEntered: (_) => setState(() => _dragging = true),
          onDragExited: (_) => setState(() => _dragging = false),
          onDragDone: (details) => _drop(details.files),
          child: Semantics(
            label: selected == null
                ? 'Choose an image or drop it here'
                : 'Open image preview',
            button: true,
            child: InkWell(
              onTap: _busy || widget.locked
                  ? null
                  : selected == null
                  ? _choose
                  : () => _inspect(selected),
              borderRadius: BorderRadius.circular(18),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                height: MediaQuery.sizeOf(context).width < 600 ? 270 : 310,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: _dragging
                      ? scheme.primary.withValues(alpha: 0.16)
                      : selected == null
                      ? scheme.primary.withValues(alpha: 0.035)
                      : theme.scaffoldBackgroundColor,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _dragging ? scheme.primary : scheme.outline,
                    width: _dragging ? 2 : 1,
                  ),
                ),
                child: _busy
                    ? const Center(child: CircularProgressIndicator())
                    : _dragging
                    ? Center(
                        child: Text(
                          'Drop your image here',
                          style: TextStyle(
                            color: scheme.primary,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      )
                    : selected == null
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: scheme.surface,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: scheme.outline),
                            ),
                            child: Icon(
                              Icons.add_photo_alternate_outlined,
                              color: scheme.primary,
                              size: 40,
                            ),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            'Drop a photo to begin',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'or browse your files',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'JPG, PNG or WebP · Up to 10 MB',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      )
                    : Image.memory(
                        selected.bytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        errorBuilder: (_, error, stack) => const Center(
                          child: Text(
                            'The image preview could not be displayed.',
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
        if (selected != null) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  selected.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: 'Enlarge image',
                icon: const Icon(Icons.zoom_in),
                onPressed: _busy || widget.locked
                    ? null
                    : () => _inspect(selected),
              ),
              IconButton(
                tooltip: 'Crop image',
                icon: const Icon(Icons.crop_rounded),
                onPressed: _busy || widget.locked
                    ? null
                    : () async {
                        final bytes = await showDialog<Uint8List>(
                          context: context,
                          builder: (_) => ScanCropDialog(bytes: selected.bytes),
                        );
                        if (bytes != null && mounted && !widget.locked) {
                          widget.onChanged(
                            SelectedScanImage(
                              name:
                                  '${selected.name.replaceFirst(RegExp(r'\.[^.]+$'), '')}_crop.png',
                              bytes: bytes,
                            ),
                          );
                        }
                      },
              ),
              IconButton(
                tooltip: 'Remove image',
                onPressed: _busy || widget.locked
                    ? null
                    : () {
                        setState(() => _error = null);
                        widget.onChanged(null);
                      },
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: scheme.error)),
        ],
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: _busy || widget.locked ? null : _choose,
          icon: const Icon(Icons.upload_outlined),
          label: Text(selected == null ? 'Upload Image' : 'Replace Image'),
        ),
        if (cameraCaptureAvailable &&
            defaultTargetPlatform == TargetPlatform.android) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _busy || widget.locked ? null : _takePhoto,
            icon: const Icon(Icons.camera_alt_outlined),
            label: const Text('Take photo'),
          ),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: selected == null || _busy || widget.locked
              ? null
              : widget.onExtract,
          icon: widget.extracting
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.document_scanner_outlined),
          label: Text(widget.extracting ? 'Extracting text…' : 'Extract Text'),
        ),
      ],
    );
  }
}
