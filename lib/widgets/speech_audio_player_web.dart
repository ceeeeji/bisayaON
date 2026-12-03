import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

/// Keeps generated audio in memory and plays only when asked.
class SpeechAudioPlayer extends StatefulWidget {
  const SpeechAudioPlayer({super.key, required this.bytes});
  final Uint8List bytes;
  @override
  State<SpeechAudioPlayer> createState() => _SpeechAudioPlayerState();
}

class _SpeechAudioPlayerState extends State<SpeechAudioPlayer> {
  late final web.HTMLAudioElement _audio;
  late String _url;
  double _position = 0, _duration = 0;
  bool _playing = false;
  String? _error;

  late final JSFunction _onTime = ((web.Event _) {
    if (mounted) setState(() => _position = _audio.currentTime);
  }).toJS;
  late final JSFunction _onMetadata = ((web.Event _) {
    if (mounted)
      setState(
        () => _duration = _audio.duration.isFinite ? _audio.duration : 0,
      );
  }).toJS;
  late final JSFunction _onPlay = ((web.Event _) {
    if (mounted) setState(() => _playing = true);
  }).toJS;
  late final JSFunction _onPause = ((web.Event _) {
    if (mounted) setState(() => _playing = false);
  }).toJS;
  late final JSFunction _onEnded = ((web.Event _) {
    if (mounted)
      setState(() {
        _playing = false;
        _position = _duration;
      });
  }).toJS;
  late final JSFunction _onError = ((web.Event _) {
    if (mounted)
      setState(() {
        _playing = false;
        _error = 'Audio could not be played. Please try again.';
      });
  }).toJS;

  String _createUrl() => web.URL.createObjectURL(
    web.Blob([widget.bytes.toJS].toJS, web.BlobPropertyBag(type: 'audio/wav')),
  );

  @override
  void initState() {
    super.initState();
    _url = _createUrl();
    _audio = web.HTMLAudioElement()
      ..preload = 'metadata'
      ..autoplay = false
      ..src = _url;
    _audio.addEventListener('timeupdate', _onTime);
    _audio.addEventListener('loadedmetadata', _onMetadata);
    _audio.addEventListener('play', _onPlay);
    _audio.addEventListener('pause', _onPause);
    _audio.addEventListener('ended', _onEnded);
    _audio.addEventListener('error', _onError);
    _audio.load();
  }

  @override
  void didUpdateWidget(SpeechAudioPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.bytes, oldWidget.bytes)) {
      _audio.pause();
      _audio.removeAttribute('src');
      web.URL.revokeObjectURL(_url);
      _url = _createUrl();
      _audio.src = _url;
      _audio.load();
      _error = null;
      _playing = false;
      _position = _duration = 0;
    }
  }

  Future<void> _toggle() async {
    if (_playing) {
      _audio.pause();
      return;
    }
    if (_duration > 0 && _position >= _duration) _audio.currentTime = 0;
    try {
      await _audio.play().toDart;
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted)
        setState(() => _error = 'Audio could not be played. Please try again.');
    }
  }

  String _clock(double seconds) {
    if (!seconds.isFinite) return '0:00';
    final total = seconds.floor();
    return '${total ~/ 60}:${(total % 60).toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _audio.removeEventListener('timeupdate', _onTime);
    _audio.removeEventListener('loadedmetadata', _onMetadata);
    _audio.removeEventListener('play', _onPlay);
    _audio.removeEventListener('pause', _onPause);
    _audio.removeEventListener('ended', _onEnded);
    _audio.removeEventListener('error', _onError);
    _audio.pause();
    _audio.removeAttribute('src');
    _audio.load();
    web.URL.revokeObjectURL(_url);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: scheme.primary.withValues(alpha: 0.22)),
          ),
          child: Row(
            children: [
              IconButton.filled(
                tooltip: _playing ? 'Pause audio' : 'Play audio',
                onPressed: _toggle,
                icon: Icon(
                  _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Cebuano audio',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(trackHeight: 4),
                      child: Slider(
                        value: _position.clamp(
                          0,
                          _duration > 0 ? _duration : 1,
                        ),
                        max: _duration > 0 ? _duration : 1,
                        onChanged: _duration > 0
                            ? (value) {
                                _audio.currentTime = value;
                                setState(() => _position = value);
                              }
                            : null,
                        semanticFormatterCallback: _clock,
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _clock(_position),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Text(
                          _clock(_duration),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(_error!, style: TextStyle(color: scheme.error)),
            ),
          ),
      ],
    );
  }
}
