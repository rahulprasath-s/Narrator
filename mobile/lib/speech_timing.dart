import 'dart:math' as math;
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

const alignmentAsset = 'word-alignment';
final _wordPattern = RegExp(r'\S+');
final _punctuation = RegExp(r'[^\p{L}\p{N}]', unicode: true);
final _sentenceEnd = RegExp(r'[.!?][”"’\)]*$');

typedef SpeechWord = ({int start, int end, Duration position});

Iterable<List<RegExpMatch>> speechChunks(String text) sync* {
  var group = <RegExpMatch>[];
  for (final word in _wordPattern.allMatches(text)) {
    if (group.isNotEmpty &&
        (word.end - group.first.start > 420 ||
            (word.start - group.first.start > 120 &&
                _sentenceEnd.hasMatch(group.last.group(0)!)))) {
      yield group;
      group = [];
    }
    group.add(word);
  }
  if (group.isNotEmpty) yield group;
}

String _normalized(String word) =>
    word.toLowerCase().replaceAll(_punctuation, '');

sherpa.OfflineRecognizer createSpeechAligner(String directory) {
  return sherpa.OfflineRecognizer(
    sherpa.OfflineRecognizerConfig(
      model: sherpa.OfflineModelConfig(
        transducer: sherpa.OfflineTransducerModelConfig(
          encoder: '$directory/encoder-epoch-99-avg-1.int8.onnx',
          decoder: '$directory/decoder-epoch-99-avg-1.int8.onnx',
          joiner: '$directory/joiner-epoch-99-avg-1.int8.onnx',
        ),
        tokens: '$directory/tokens.txt',
        numThreads: 2,
        debug: false,
      ),
    ),
  );
}

List<SpeechWord> alignSpeechChunk({
  required sherpa.OfflineRecognizer recognizer,
  required sherpa.GeneratedAudio audio,
  required List<RegExpMatch> sourceWords,
  required int sampleOffset,
}) {
  final stream = recognizer.createStream();
  try {
    stream.acceptWaveform(samples: audio.samples, sampleRate: audio.sampleRate);
    recognizer.decode(stream);
    final result = recognizer.getResult(stream);
    final duration = audio.samples.length / audio.sampleRate;
    final offsets = matchSpeechWords(
      [for (final word in sourceWords) word.group(0)!],
      result.tokens,
      result.timestamps,
      duration,
    );
    final startSeconds = sampleOffset / audio.sampleRate;
    return [
      for (final (index, seconds) in offsets.indexed)
        (
          start: sourceWords[index].start,
          end: sourceWords[index].end,
          position: Duration(
            microseconds:
                ((startSeconds + seconds) * Duration.microsecondsPerSecond)
                    .round(),
          ),
        ),
    ];
  } finally {
    stream.free();
  }
}

/// Match word starts from the recording to the original text. Interpolate
/// unrecognized words between matched starts, such as numbers read aloud.
List<double> matchSpeechWords(
  List<String> source,
  List<String> tokens,
  List<double> timestamps,
  double duration,
) {
  if (source.isEmpty || tokens.isEmpty || tokens.length != timestamps.length) {
    return [];
  }
  final transcript = StringBuffer();
  final tokenEnds = <int>[];
  for (final token in tokens) {
    transcript.write(token.replaceAll('▁', ' '));
    tokenEnds.add(transcript.length);
  }

  final heard = <String>[];
  final starts = <double>[];
  var tokenIndex = 0;
  for (final word in _wordPattern.allMatches(transcript.toString())) {
    while (tokenIndex < tokenEnds.length &&
        tokenEnds[tokenIndex] <= word.start) {
      tokenIndex++;
    }
    final normalized = _normalized(word.group(0)!);
    if (tokenIndex == tokenEnds.length || normalized.isEmpty) continue;
    final time = timestamps[tokenIndex];
    if (!time.isFinite) continue;
    heard.add(normalized);
    starts.add(time.clamp(starts.lastOrNull ?? 0, duration).toDouble());
  }
  if (heard.isEmpty) return [];

  // Longest common subsequence keeps matches ordered when words repeat.
  final expected = source.map(_normalized).toList();
  final scores = List.generate(
    expected.length + 1,
    (_) => Uint16List(heard.length + 1),
  );
  for (var i = expected.length - 1; i >= 0; i--) {
    for (var j = heard.length - 1; j >= 0; j--) {
      scores[i][j] = expected[i].isNotEmpty && expected[i] == heard[j]
          ? scores[i + 1][j + 1] + 1
          : math.max(scores[i + 1][j], scores[i][j + 1]);
    }
  }
  if (scores[0][0] == 0) return [];

  final offsets = List<double>.filled(expected.length, 0);
  var lastIndex = -1;
  var lastTime = 0.0;
  void addAnchor(int index, double time) {
    for (var k = lastIndex + 1; k < index; k++) {
      final fraction =
          (k - math.max(0, lastIndex)) / (index - math.max(0, lastIndex));
      offsets[k] = lastTime + (time - lastTime) * fraction;
    }
    if (index < offsets.length) offsets[index] = time;
    lastIndex = index;
    lastTime = time;
  }

  var i = 0;
  var j = 0;
  while (i < expected.length && j < heard.length) {
    if (expected[i].isNotEmpty && expected[i] == heard[j]) {
      addAnchor(i, starts[j]);
      i++;
      j++;
    } else if (scores[i + 1][j] >= scores[i][j + 1]) {
      i++;
    } else {
      j++;
    }
  }
  addAnchor(offsets.length, duration);
  return offsets;
}

int activeSpeechWord(List<SpeechWord> words, Duration position) {
  var lo = 0;
  var hi = words.length;
  while (lo < hi) {
    final mid = (lo + hi) ~/ 2;
    if (words[mid].position <= position) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo - 1;
}
