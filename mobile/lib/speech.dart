import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'speech_timing.dart';

const _modelName = 'kitten-nano-en-v0_8-int8';
Future<Directory>? _preparingModel;
Future<Directory>? _preparingAlignment;

class _SpeechFailure implements Exception {
  const _SpeechFailure(this.stage, this.error);

  final String stage;
  final Object error;
}

Future<Directory> _prepareAssets(String name, String requiredFile) async {
  final cache = await getApplicationCacheDirectory();
  final directory = Directory('${cache.path}/$name');
  final ready = File('${directory.path}/.ready');
  if (await ready.exists()) return directory;

  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  final prefix = 'assets/$name/';
  final assets = manifest.listAssets().where((name) => name.startsWith(prefix));
  if (!assets.contains('$prefix$requiredFile')) {
    throw StateError(
      'The bundled $name model is missing from the asset manifest.',
    );
  }
  for (final asset in assets) {
    final destination = File(
      '${directory.path}/${asset.substring(prefix.length)}',
    );
    await destination.parent.create(recursive: true);
    final bytes = await rootBundle.load(asset);
    await destination.writeAsBytes(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
  }
  await ready.create();
  return directory;
}

Future<Directory> _getModel() async {
  final preparation = _preparingModel ??= _prepareAssets(
    _modelName,
    'model.int8.onnx',
  );
  try {
    return await preparation;
  } catch (_) {
    if (identical(_preparingModel, preparation)) _preparingModel = null;
    rethrow;
  }
}

Future<Directory?> _getAlignmentModel() async {
  final preparation = _preparingAlignment ??= _prepareAssets(
    alignmentAsset,
    'tokens.txt',
  );
  try {
    return await preparation;
  } catch (_) {
    if (identical(_preparingAlignment, preparation)) _preparingAlignment = null;
    return null;
  }
}

Future<List<SpeechWord>> _generateSpeech(
  String text,
  String model,
  String output,
  String? alignment,
) {
  return Isolate.run(() {
    var stage = 'Loading the offline speech library';
    sherpa.OfflineTts? engine;
    sherpa.OfflineRecognizer? recognizer;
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
      if (alignment != null) {
        try {
          recognizer = createSpeechAligner(alignment);
        } catch (_) {
          // Keep the existing Listen path available if alignment cannot load.
        }
      }

      final chunks = <Float32List>[];
      final timings = <SpeechWord>[];
      var sampleCount = 0;
      var sampleRate = 0;
      if (recognizer case final aligner?) {
        for (final words in speechChunks(text)) {
          final audio = engine.generate(
            text: text.substring(words.first.start, words.last.end),
          );
          if (audio.samples.isEmpty) continue;
          sampleRate = audio.sampleRate;
          try {
            timings.addAll(
              alignSpeechChunk(
                recognizer: aligner,
                audio: audio,
                sourceWords: words,
                sampleOffset: sampleCount,
              ),
            );
          } catch (_) {
            // A failed measurement should not discard a valid recording.
          }
          chunks.add(audio.samples);
          sampleCount += audio.samples.length;
        }
      } else {
        final audio = engine.generate(text: text);
        chunks.add(audio.samples);
        sampleRate = audio.sampleRate;
        sampleCount = audio.samples.length;
      }

      if (sampleCount == 0) {
        throw StateError('KittenTTS returned no audio samples.');
      }

      stage = 'Writing the audio file';
      final samples = Float32List(sampleCount);
      var offset = 0;
      for (final chunk in chunks) {
        samples.setRange(offset, offset + chunk.length, chunk);
        offset += chunk.length;
      }
      if (!sherpa.writeWave(
        filename: output,
        samples: samples,
        sampleRate: sampleRate,
      )) {
        throw StateError('KittenTTS could not write the WAV recording.');
      }
      return timings;
    } catch (error) {
      // Only strings cross the isolate boundary in a diagnostic error.
      throw _SpeechFailure(stage, error.toString());
    } finally {
      recognizer?.free();
      engine?.free();
    }
  });
}

class SpeechButton extends StatefulWidget {
  const SpeechButton({
    required this.text,
    this.label = 'Listen',
    this.showTranscript = false,
    this.leading,
    super.key,
  });

  final String text;
  final String label;
  final bool showTranscript;
  final Widget? leading;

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

  List<SpeechWord> words = const [];
  int current = -1;
  int revision = 0;
  bool seeking = false;

  void finished() {
    if (identical(_active, this)) _active = null;
    setState(() {
      playing = false;
      current = -1;
    });
  }

  Future<void> stop() async {
    finished();
    await player?.stop();
  }

  Future<void> release() async {
    revision++;
    final playback = player;
    final folder = recording;
    player = null;
    recording = null;
    words = const [];
    playing = generating = seeking = false;
    current = -1;
    if (identical(_active, this)) _active = null;
    await playback?.dispose();
    if (folder != null && await folder.exists()) {
      await folder.delete(recursive: true);
    }
  }

  @override
  void didUpdateWidget(SpeechButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text ||
        widget.showTranscript != oldWidget.showTranscript) {
      unawaited(release());
    }
  }

  Future<void> playFrom(Duration position) async {
    final playback = player;
    if (playback == null || seeking) return;
    seeking = true;
    try {
      if (playing) {
        await playback.seek(position);
      } else {
        final previous = _active;
        _active = this;
        if (previous != null && previous != this) await previous.stop();
        if (player != playback || _active != this) return;
        setState(() => playing = true);
        await playback.play(
          DeviceFileSource('${recording!.path}/speech.wav'),
          position: position == Duration.zero ? null : position,
        );
      }
      if (player == playback && playing) {
        setState(() => current = activeSpeechWord(words, position));
      }
    } catch (error) {
      if (player != playback) return;
      await release();
      if (mounted) {
        setState(() {});
        await showFailure('Playing the recording', error);
      }
    } finally {
      if (player == playback) seeking = false;
    }
  }

  Future<void> listen() async {
    if (generating || widget.text.trim().isEmpty) return;
    if (playing) return stop();
    if (player != null) return playFrom(Duration.zero);
    final version = revision;
    final text = widget.text;
    final transcript = widget.showTranscript;
    setState(() => generating = true);
    Directory? folder;
    var stage = 'Unpacking the speech model';
    try {
      final model = await _getModel();
      final alignment = transcript ? await _getAlignmentModel() : null;
      stage = 'Creating a temporary audio directory';
      final cache = await getApplicationCacheDirectory();
      await cache.create(recursive: true);
      folder = await cache.createTemp('narrator-audio-');
      if (version != revision) return;
      stage = 'Running speech in the background';
      final markers = await _generateSpeech(
        text,
        model.path,
        '${folder.path}/speech.wav',
        alignment?.path,
      );
      if (version != revision) return;
      stage = 'Starting playback';
      final playback = AudioPlayer();
      player = playback;
      recording = folder;
      folder = null;
      words = markers;
      playback.onPlayerComplete.listen((_) {
        if (player == playback && playing) finished();
      });
      playback.onPositionChanged.listen((position) {
        if (player != playback || !playing || seeking) return;
        final index = activeSpeechWord(words, position);
        if (index != current) setState(() => current = index);
      });
      await playFrom(Duration.zero);
    } catch (error) {
      if (version != revision) return;
      if (error is _SpeechFailure) {
        await showFailure(error.stage, error.error);
      } else {
        await showFailure(stage, error);
      }
    } finally {
      if (folder != null) await folder.delete(recursive: true);
      if (version == revision) setState(() => generating = false);
    }
  }

  @override
  void dispose() {
    unawaited(release());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final control = TextButton.icon(
      onPressed: generating || widget.text.trim().isEmpty ? null : listen,
      icon: Icon(playing ? Icons.stop : Icons.play_arrow),
      label: Text(
        generating ? 'Preparing…' : (playing ? 'Stop' : widget.label),
      ),
    );
    if (!widget.showTranscript) {
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        children: [?widget.leading, control],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          children: [
            ?widget.leading,
            control,
            if (player != null)
              Text(
                words.isEmpty
                    ? 'Word timing unavailable'
                    : 'Tap a word to jump',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (words.isEmpty)
          Text(widget.text, style: _scriptStyle)
        else
          TimedTranscript(
            text: widget.text,
            words: words,
            current: current,
            onSeek: playFrom,
          ),
      ],
    );
  }
}

const _scriptStyle = TextStyle(fontSize: 16, height: 1.6);

class TimedTranscript extends StatefulWidget {
  const TimedTranscript({
    required this.text,
    required this.words,
    required this.current,
    required this.onSeek,
    super.key,
  });
  final String text;
  final List<SpeechWord> words;
  final int current;
  final ValueChanged<Duration> onSeek;

  @override
  State<TimedTranscript> createState() => _TimedTranscriptState();
}

class _TimedTranscriptState extends State<TimedTranscript> {
  final taps = <TapGestureRecognizer>[];

  @override
  void dispose() {
    for (final tap in taps) {
      tap.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final spans = <InlineSpan>[];
    var offset = 0;
    for (final (i, word) in widget.words.indexed) {
      if (offset < word.start) {
        spans.add(TextSpan(text: widget.text.substring(offset, word.start)));
      }
      if (i == taps.length) {
        taps.add(
          TapGestureRecognizer()
            ..onTap = () => widget.onSeek(widget.words[i].position),
        );
      }
      spans.add(
        TextSpan(
          text: widget.text.substring(word.start, word.end),
          recognizer: taps[i],
          style: i == widget.current
              ? TextStyle(
                  backgroundColor: colors.primary,
                  color: colors.onPrimary,
                )
              : null,
        ),
      );
      offset = word.end;
    }
    spans.add(TextSpan(text: widget.text.substring(offset)));
    return Text.rich(TextSpan(children: spans), style: _scriptStyle);
  }
}
