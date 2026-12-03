import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

/// Holds generated audio only for the lifetime of this player.
class SpeechAudioPlayer extends StatefulWidget {
  const SpeechAudioPlayer({super.key, required this.bytes});

  final Uint8List bytes;

  @override
  State<SpeechAudioPlayer> createState() => _SpeechAudioPlayerState();
}

class _SpeechAudioPlayerState extends State<SpeechAudioPlayer> {
  web.HTMLAudioElement? _audio;
  late String _url;
  String? _error;
  late final JSFunction _onError = ((web.Event _) {
    if (mounted) {
      setState(
        () => _error =
            'This audio could not be played. Please generate it again.',
      );
    }
  }).toJS;

  @override
  void initState() {
    super.initState();
    _url = _createUrl();
  }

  String _createUrl() => web.URL.createObjectURL(
    web.Blob([widget.bytes.toJS].toJS, web.BlobPropertyBag(type: 'audio/wav')),
  );

  @override
  void didUpdateWidget(SpeechAudioPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.bytes, oldWidget.bytes)) {
      _audio?.pause();
      web.URL.revokeObjectURL(_url);
      _url = _createUrl();
      _error = null;
      _audio?.src = _url;
    }
  }

  @override
  void dispose() {
    final audio = _audio;
    if (audio != null) {
      audio.removeEventListener('error', _onError);
      audio.pause();
      audio.removeAttribute('src');
      audio.load();
    }
    web.URL.revokeObjectURL(_url);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(
        height: 54,
        child: HtmlElementView.fromTagName(
          tagName: 'audio',
          onElementCreated: (element) {
            final audio = element as web.HTMLAudioElement;
            _audio = audio;
            audio
              ..controls = true
              ..autoplay = false
              ..preload = 'metadata'
              ..src = _url;
            audio.style.width = '100%';
            audio.style.colorScheme =
                Theme.of(context).brightness == Brightness.dark
                ? 'dark'
                : 'light';
            audio.setAttribute('aria-label', 'Generated Cebuano speech');
            audio.addEventListener('error', _onError);
          },
        ),
      ),
      if (_error != null)
        Semantics(
          liveRegion: true,
          child: Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
    ],
  );
}
