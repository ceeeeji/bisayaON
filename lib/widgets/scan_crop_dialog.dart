import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Lets a user select a rectangle from the original image before upload.
class ScanCropDialog extends StatefulWidget {
  const ScanCropDialog({super.key, required this.bytes});
  final Uint8List bytes;
  @override
  State<ScanCropDialog> createState() => _ScanCropDialogState();
}

class _ScanCropDialogState extends State<ScanCropDialog> {
  ui.Image? _image;
  Rect? _selection;
  Offset? _start;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  Future<void> _decode() async {
    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(widget.bytes);
      final frame = await codec.getNextFrame();
      if (mounted)
        setState(() => _image = frame.image);
      else
        frame.image.dispose();
    } catch (_) {
      if (mounted) setState(() => _error = 'This image could not be cropped.');
    } finally {
      codec?.dispose();
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _crop() async {
    final image = _image;
    final selection = _selection;
    if (image == null || selection == null || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    ui.Image? cropped;
    try {
      final left = (selection.left * image.width).floor().clamp(
        0,
        image.width - 1,
      );
      final top = (selection.top * image.height).floor().clamp(
        0,
        image.height - 1,
      );
      final width = (selection.width * image.width).ceil().clamp(
        1,
        image.width - left,
      );
      final height = (selection.height * image.height).ceil().clamp(
        1,
        image.height - top,
      );
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImageRect(
        image,
        Rect.fromLTWH(
          left.toDouble(),
          top.toDouble(),
          width.toDouble(),
          height.toDouble(),
        ),
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        Paint(),
      );
      final picture = recorder.endRecording();
      cropped = await picture.toImage(width, height);
      picture.dispose();
      final data = await cropped.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('No image data');
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      if (bytes.length > 10 * 1024 * 1024) {
        throw const FormatException(
          'The cropped image is too large. Select a smaller area.',
        );
      }
      if (mounted) Navigator.of(context).pop(bytes);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted)
        setState(
          () => _error = 'Could not crop this image. Try another selection.',
        );
    } finally {
      cropped?.dispose();
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 650, maxHeight: 750),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Crop image',
                      style: Theme.of(context).textTheme.titleLarge,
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
              const Text('Drag over the area you want to scan.'),
              const SizedBox(height: 16),
              Flexible(
                child: image == null
                    ? Center(
                        child: _error == null
                            ? const CircularProgressIndicator()
                            : Text(_error!),
                      )
                    : Center(
                        child: AspectRatio(
                          aspectRatio: image.width / image.height,
                          child: LayoutBuilder(
                            builder: (context, box) {
                              Offset normalized(Offset local) => Offset(
                                (local.dx / box.maxWidth).clamp(0.0, 1.0),
                                (local.dy / box.maxHeight).clamp(0.0, 1.0),
                              );
                              return GestureDetector(
                                onPanStart: (details) => setState(() {
                                  _start = normalized(details.localPosition);
                                  _selection = null;
                                }),
                                onPanUpdate: (details) => setState(() {
                                  final start = _start;
                                  if (start != null)
                                    _selection = Rect.fromPoints(
                                      start,
                                      normalized(details.localPosition),
                                    );
                                }),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    RawImage(image: image, fit: BoxFit.fill),
                                    CustomPaint(
                                      painter: _CropOverlay(
                                        _selection,
                                        scheme.primary,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ),
              ),
              if (_error != null && image != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: scheme.error)),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed:
                        _saving ||
                            _selection == null ||
                            _selection!.width < .01 ||
                            _selection!.height < .01
                        ? null
                        : _crop,
                    child: Text(_saving ? 'Cropping…' : 'Use crop'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CropOverlay extends CustomPainter {
  const _CropOverlay(this.selection, this.color);
  final Rect? selection;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final chosen = selection;
    if (chosen == null) return;
    final rect = Rect.fromLTRB(
      chosen.left * size.width,
      chosen.top * size.height,
      chosen.right * size.width,
      chosen.bottom * size.height,
    );
    final shade = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(rect);
    canvas.drawPath(shade, Paint()..color = Colors.black.withValues(alpha: .5));
    final border = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    canvas.drawRect(rect, border);
  }

  @override
  bool shouldRepaint(covariant _CropOverlay old) =>
      old.selection != selection || old.color != color;
}
