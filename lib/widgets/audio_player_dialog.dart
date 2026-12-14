import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

class AudioPlayerDialog extends StatefulWidget {
  const AudioPlayerDialog({super.key, required this.file, this.caption});

  final File file;

  /// 额外说明，例如「录音 #57607 · 指标 0.812 · 峰值 1000Hz」。
  final String? caption;

  @override
  State<AudioPlayerDialog> createState() => _AudioPlayerDialogState();
}

class _AudioPlayerDialogState extends State<AudioPlayerDialog> {
  final AudioPlayer _player = AudioPlayer();
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _player.onDurationChanged.listen((d) {
      if (mounted) setState(() => _duration = d);
    });
    _player.onPositionChanged.listen((p) {
      if (mounted && !_dragging) setState(() => _position = p);
    });
    _player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _position = Duration.zero);
    });
    _player.setSourceDeviceFile(widget.file.path).then((_) => _player.resume());
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final maxMs = _duration.inMilliseconds.toDouble().clamp(1.0, double.infinity);
    return AlertDialog(
      title: const Text('录音试听'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.file.path.split(Platform.pathSeparator).last),
            if (widget.caption != null && widget.caption!.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                widget.caption!.trim(),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12.5, height: 1.4),
              ),
            ],
            const SizedBox(height: 12),
            Slider(
              value: (_dragging ? _position.inMilliseconds.toDouble() : _position.inMilliseconds.toDouble()).clamp(0.0, maxMs),
              max: maxMs,
              onChanged: (value) {
                setState(() {
                  _dragging = true;
                  _position = Duration(milliseconds: value.round());
                });
              },
              onChangeEnd: (value) async {
                await _player.seek(Duration(milliseconds: value.round()));
                _dragging = false;
              },
            ),
            Text('${_format(_position)} / ${_format(_duration)}'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  String _format(Duration d) =>
      '${d.inMinutes.toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
}
