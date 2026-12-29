import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

const _modelName = 'kitten-nano-en-v0_8-int8';
Future<Directory>? _preparingModel;

Future<Directory> _prepareModel() async {
  final cache = await getApplicationCacheDirectory();
  final directory = Directory('${cache.path}/$_modelName');
  final ready = File('${directory.path}/.ready');
  if (await ready.exists()) return directory;

  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  const prefix = 'assets/$_modelName/';
  for (final asset in manifest.listAssets().where((name) => name.startsWith(prefix))) {
    final destination = File('${directory.path}/${asset.substring(prefix.length)}');
    await destination.parent.create(recursive: true);
    final bytes = await rootBundle.load(asset);
    await destination.writeAsBytes(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
  }
  await ready.create();
  return directory;
}

Future<void> _generateSpeech(String text, String model, String output) {
  return Isolate.run(() {
    sherpa.initBindings();
    final engine = sherpa.OfflineTts(
      sherpa.OfflineTtsConfig(
        model: sherpa.OfflineTtsModelConfig(
          kitten: sherpa.OfflineTtsKittenModelConfig(
            model: '$model/model.int8.onnx',
            voices: '$model/voices.bin',
            tokens: '$model/tokens.txt',
            dataDir: '$model/espeak-ng-data',
          ),
          numThreads: 2,
        ),
      ),
    );
    try {
      final audio = engine.generate(text: text);
      if (audio.samples.isEmpty || !sherpa.writeWave(
        filename: output,
        samples: audio.samples,
        sampleRate: audio.sampleRate,
      )) {
        throw StateError('The speech model produced no recording.');
      }
    } finally {
      engine.free();
    }
  });
}

class SpeechButton extends StatefulWidget {
  const SpeechButton({required this.text, super.key});

  final String text;

  @override
  State<SpeechButton> createState() => _SpeechButtonState();
}

class _SpeechButtonState extends State<SpeechButton> {
  static _SpeechButtonState? _active;
  AudioPlayer? player;
  Directory? recording;
  bool generating = false;
  bool playing = false;

  Future<void> stop({bool update = true}) async {
    final playback = player;
    final folder = recording;
    player = null;
    recording = null;
    if (identical(_active, this)) _active = null;
    if (update && mounted && playing) setState(() => playing = false);
    await playback?.dispose();
    if (folder != null && await folder.exists()) await folder.delete(recursive: true);
  }

  Future<void> listen() async {
    if (playing) {
      await stop();
      return;
    }
    final text = widget.text.trim();
    if (generating || text.isEmpty) return;
    setState(() => generating = true);
    Directory? folder;
    try {
      final model = await (_preparingModel ??= _prepareModel());
      final cache = await getApplicationCacheDirectory();
      folder = await cache.createTemp('narrator-audio-');
      final output = '${folder.path}/speech.wav';
      await _generateSpeech(text, model.path, output);
      if (!mounted || text != widget.text.trim()) return;
      await _active?.stop();
      if (!mounted || text != widget.text.trim()) return;
      final playback = AudioPlayer();
      player = playback;
      recording = folder;
      folder = null;
      _active = this;
      playback.onPlayerComplete.listen((_) => unawaited(stop()));
      await playback.play(DeviceFileSource(output));
      if (mounted && identical(player, playback)) setState(() => playing = true);
    } catch (_) {
      if (recording != null) await stop();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not generate or play local speech.')),
        );
      }
    } finally {
      if (folder != null) await folder.delete(recursive: true);
      if (mounted) setState(() => generating = false);
    }
  }

  @override
  void dispose() {
    unawaited(stop(update: false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: generating || widget.text.trim().isEmpty ? null : listen,
      icon: Icon(playing ? Icons.stop : Icons.play_arrow),
      label: Text(generating ? 'Preparing…' : (playing ? 'Stop' : 'Listen')),
    );
  }
}
