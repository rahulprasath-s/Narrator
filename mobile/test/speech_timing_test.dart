import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:narrator_mobile/speech.dart';
import 'package:narrator_mobile/speech_timing.dart';

void main() {
  test('matches repeated words, subwords and a spoken number', () {
    expect(
      matchSpeechWords(
        ['News,', '12', 'new', 'news!'],
        ['▁NE', 'WS', '▁TWELVE', '▁NEW', '▁NEWS'],
        [0, .12, .35, .8, 1.1],
        1.6,
      ),
      [0, .4, .8, 1.1],
    );
    expect(matchSpeechWords(['No'], ['▁YES'], [0], 1), isEmpty);
  });

  test('chunks preserve source offsets across paragraphs', () {
    final text = '  ${"An example. " * 40}\n\nLast word.';
    final groups = speechChunks(text).toList();
    expect(groups.length, greaterThan(1));
    expect(
      groups.expand((g) => g).map((w) => text.substring(w.start, w.end)),
      text.trim().split(RegExp(r'\s+')),
    );
  });

  testWidgets(
    'highlight follows playback and each repeated word seeks independently',
    (tester) async {
      const words = [
        (start: 0, end: 4, position: Duration.zero),
        (start: 6, end: 10, position: Duration(seconds: 1)),
      ];
      final seeks = <Duration>[];
      Future<void> render(int ms) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TimedTranscript(
                text: 'news\n\nnews',
                words: words,
                current: activeSpeechWord(words, Duration(milliseconds: ms)),
                onSeek: seeks.add,
              ),
            ),
          ),
        );
      }

      final finder = find.descendant(
        of: find.byType(TimedTranscript),
        matching: find.byType(RichText),
      );
      TextSpan span(int i) =>
          (tester.widget<RichText>(finder).text as TextSpan).children!
                  .whereType<TextSpan>()
                  .firstWhere((s) => s.children != null)
                  .children![i]
              as TextSpan;
      await render(1000);
      expect(span(2).style?.backgroundColor, isNotNull);
      await tester.tapAt(tester.getBottomLeft(finder) + const Offset(8, -12));
      await render(20);
      expect(span(0).style?.backgroundColor, isNotNull);
      expect(span(2).style?.backgroundColor, isNull);
      await tester.tapAt(tester.getTopLeft(finder) + const Offset(8, 12));
      expect(seeks, [const Duration(seconds: 1), Duration.zero]);
    },
  );
}
