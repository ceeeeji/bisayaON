import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class SpeechAudioPlayer extends StatefulWidget {
  const SpeechAudioPlayer({super.key, required this.bytes});
  final Uint8List bytes;
  @override
  State<SpeechAudioPlayer> createState() => _SpeechAudioPlayerState();
}

class _SpeechAudioPlayerState extends State<SpeechAudioPlayer> {
  static const _channel = MethodChannel('bisayaon/audio');
  Timer? _poll;
  bool _busy = false, _playing = false, _completed = false;
  int _position = 0, _duration = 0;
  String? _error;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(milliseconds: 350), (_) => _update());
  }

  Future<void> _update() async {
    if (_busy || !mounted) return;
    final revision = _revision;
    try {
      final status = await _channel.invokeMapMethod<String, dynamic>('status');
      if (!mounted || revision != _revision || status == null) return;
      setState(() {
        _position = status['position'] as int? ?? 0;
        _duration = status['duration'] as int? ?? 0;
        _playing = status['playing'] as bool? ?? false;
        _completed = status['completed'] as bool? ?? false;
      });
    } catch (_) {
      /* Errors are shown when a playback action is requested. */
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    final revision = _revision;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_playing) {
        await _channel.invokeMethod<void>('pause');
      } else {
        await _channel.invokeMethod<void>('play', widget.bytes);
      }
      await _updateAfterAction(revision);
    } catch (_) {
      if (mounted && revision == _revision) {
        setState(() => _error = 'Audio could not be played. Please try again.');
      }
    } finally {
      if (mounted && revision == _revision) setState(() => _busy = false);
    }
  }

  Future<void> _updateAfterAction(int revision) async {
    final status = await _channel.invokeMapMethod<String, dynamic>('status');
    if (!mounted || revision != _revision || status == null) return;
    setState(() {
      _position = status['position'] as int? ?? 0;
      _duration = status['duration'] as int? ?? 0;
      _playing = status['playing'] as bool? ?? false;
      _completed = status['completed'] as bool? ?? false;
    });
  }

  Future<void> _seek(double value) async {
    try {
      await _channel.invokeMethod<void>('seek', value.round());
      if (mounted) setState(() => _position = value.round());
    } catch (_) {
      if (mounted)
        setState(() => _error = 'Could not move through this audio.');
    }
  }

  String _time(int milliseconds) {
    final seconds = milliseconds ~/ 1000;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  void didUpdateWidget(covariant SpeechAudioPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bytes, widget.bytes)) {
      _revision++;
      _position = _duration = 0;
      _playing = _completed = false;
      _error = null;
      unawaited(_channel.invokeMethod<void>('stop').catchError((Object _) {}));
    }
  }

  @override
  void dispose() {
    _revision++;
    _poll?.cancel();
    unawaited(_channel.invokeMethod<void>('stop').catchError((Object _) {}));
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
                tooltip: _playing
                    ? 'Pause audio'
                    : _completed
                    ? 'Replay audio'
                    : 'Play audio',
                onPressed: _busy ? null : _toggle,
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
                        value: _position.toDouble().clamp(
                          0,
                          _duration > 0 ? _duration.toDouble() : 1,
                        ),
                        max: _duration > 0 ? _duration.toDouble() : 1,
                        onChanged: _duration > 0
                            ? (value) => _seek(value)
                            : null,
                        semanticFormatterCallback: (value) =>
                            _time(value.round()),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _time(_position),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Text(
                          _time(_duration),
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
