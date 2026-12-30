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

class _SpeechFailure implements Exception {
  const _SpeechFailure(this.stage, this.error);

  final String stage;
  final Object error;
}

Future<Directory> _prepareModel() async {
  final cache = await getApplicationCacheDirectory();
  final directory = Directory('${cache.path}/$_modelName');
  final ready = File('${directory.path}/.ready');
  if (await ready.exists()) return directory;

  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  const prefix = 'assets/$_modelName/';
  final assets = manifest.listAssets().where((name) => name.startsWith(prefix));
  if (!assets.contains('${prefix}model.int8.onnx')) {
    throw StateError('The bundled KittenTTS model is missing from the asset manifest.');
  }
  for (final asset in assets) {
    final destination = File('${directory.path}/${asset.substring(prefix.length)}');
    await destination.parent.create(recursive: true);
    final bytes = await rootBundle.load(asset);
    await destination.writeAsBytes(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
  }
  await ready.create();
  return directory;
}

Future<Directory> _getModel() async {
  final preparation = _preparingModel ??= _prepareModel();
  try {
    return await preparation;
  } catch (_) {
    if (identical(_preparingModel, preparation)) _preparingModel = null;
    rethrow;
  }
}

Future<void> _generateSpeech(String text, String model, String output) {
  return Isolate.run(() {
    var stage = 'Loading the Android speech library';
    sherpa.OfflineTts? engine;
    try {
      sherpa.initBindings();
      stage = 'Opening the KittenTTS model';
      engine = sherpa.OfflineTts(
        sherpa.OfflineTtsConfig(
          model: sherpa.OfflineTtsModelConfig(
            kitten: sherpa.OfflineTtsKittenModelConfig(
              model: '$model/model.int8.onnx',
              voices: '$model/voices.bin',
              tokens: '$model/tokens.txt',
              dataDir: '$model/espeak-ng-data',
            ),
            numThreads: 2,
            debug: false,
          ),
        ),
      );
      stage = 'Synthesizing speech';
      final audio = engine.generate(text: text);
      if (audio.samples.isEmpty) {
        throw StateError('KittenTTS returned no audio samples.');
      }

      stage = 'Writing the audio file';
      if (!sherpa.writeWave(
        filename: output,
        samples: audio.samples,
        sampleRate: audio.sampleRate,
      )) {
        throw StateError('KittenTTS could not write the WAV recording.');
      }
    } catch (error) {
      // Only strings cross the isolate boundary in a diagnostic error.
      throw _SpeechFailure(stage, error.toString());
    } finally {
      engine?.free();
    }
  });
}

class SpeechButton extends StatefulWidget {
  const SpeechButton({
    required this.text,
    this.label = 'Listen',
    super.key,
  });

  final String text;
  final String label;

  @override
  State<SpeechButton> createState() => _SpeechButtonState();
}

class _SpeechButtonState extends State<SpeechButton> {
  static _SpeechButtonState? _active;
  AudioPlayer? player;
  Directory? recording;
  bool generating = false;
  bool playing = false;

  Future<void> showFailure(String stage, Object error) {
    final diagnostic = 'Stage: $stage\n\n$error';
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Offline speech diagnostics'),
        content: SingleChildScrollView(child: SelectableText(diagnostic)),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: diagnostic));
              if (!context.mounted) return;
              Navigator.of(context).pop();
            },
            child: const Text('Copy details'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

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
    var stage = 'Unpacking the speech model';
    try {
      final model = await _getModel();
      stage = 'Creating a temporary audio directory';
      final cache = await getApplicationCacheDirectory();
      await cache.create(recursive: true);
      folder = await cache.createTemp('narrator-audio-');
      final output = '${folder.path}/speech.wav';
      stage = 'Running speech in the background';
      await _generateSpeech(text, model.path, output);
      if (!mounted || text != widget.text.trim()) return;
      stage = 'Starting Android audio playback';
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
    } catch (error) {
      if (recording != null) await stop();
      if (mounted) {
        if (error is _SpeechFailure) {
          await showFailure(error.stage, error.error);
        } else {
          await showFailure(stage, error);
        }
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
      label: Text(generating ? 'Preparing…' : (playing ? 'Stop' : widget.label)),
    );
  }
}
