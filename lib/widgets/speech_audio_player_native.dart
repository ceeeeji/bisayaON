import 'dart:async';
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

class SpeechAudioPlayer extends StatefulWidget {
  const SpeechAudioPlayer({super.key, required this.bytes});
  final Uint8List bytes;
  @override
  State<SpeechAudioPlayer> createState() => _SpeechAudioPlayerState();
}

class _SpeechAudioPlayerState extends State<SpeechAudioPlayer> {
  final _player = AudioPlayer();
  bool _busy = false;
  bool _playing = false;
  bool _loaded = false;
  String? _error;
  late final StreamSubscription<PlayerState> _state;
  late final StreamSubscription<void> _completion;
  Future<void> _pending = Future<void>.value();
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _state = _player.onPlayerStateChanged.listen((state) {
      if (mounted) setState(() => _playing = state == PlayerState.playing);
    });
    _completion = _player.onPlayerComplete.listen((_) {
      if (mounted) setState(() { _playing = false; _loaded = false; });
    });
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final task = _pending.then((_) => action());
    _pending = task.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return task;
  }

  Future<void> _toggle() async {
    if (_busy) return;
    final revision = _revision;
    final bytes = widget.bytes;
    setState(() { _busy = true; _error = null; });
    try {
      await _enqueue(() async {
        if (!mounted || revision != _revision) return;
        if (_playing) {
          await _player.pause();
        } else if (_loaded) {
          await _player.resume();
        } else {
          await _player.play(BytesSource(bytes, mimeType: 'audio/wav'));
          if (mounted && revision == _revision) _loaded = true;
        }
      });
    } catch (_) {
      if (mounted && revision == _revision) setState(() {
        _loaded = false;
        _error = 'This audio could not be played. Please generate it again.';
      });
    } finally {
      if (mounted && revision == _revision) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    final revision = ++_revision;
    setState(() {
      _loaded = false;
      _playing = false;
      _busy = true;
      _error = null;
    });
    try {
      await _enqueue(() => _player.release());
    } catch (_) {
      if (mounted && revision == _revision) {
        _error = 'Could not reset audio. Generate the speech again.';
      }
    } finally {
      if (mounted && revision == _revision) setState(() => _busy = false);
    }
  }

  @override
  void didUpdateWidget(covariant SpeechAudioPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bytes, widget.bytes)) unawaited(_reset());
  }

  @override
  void dispose() {
    _revision++;
    unawaited(_state.cancel());
    unawaited(_completion.cancel());
    unawaited(_enqueue(() => _player.dispose()).catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.tonalIcon(
          onPressed: _busy ? null : _toggle,
          icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
          label: Text(_playing ? 'Pause' : _loaded ? 'Resume' : 'Play audio'),
        ),
        OutlinedButton.icon(
          onPressed: _busy || !_loaded ? null : () => unawaited(_reset()),
          icon: const Icon(Icons.stop_rounded), label: const Text('Stop'),
        ),
      ]),
      if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ],
  );
}
