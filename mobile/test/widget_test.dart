import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:narrator_mobile/main.dart';
import 'package:narrator_mobile/device_services.dart';
import 'package:narrator_mobile/narrator_theme.dart';

BriefStory fixture(String title, String summary, {String? link}) =>
    parseBriefStory({
      'id': title,
      'properties': {
        'Title': {
          'title': [
            {'plain_text': title},
          ],
        },
        'Summary': {
          'rich_text': [
            {'plain_text': summary},
          ],
        },
        'Description': {
          'rich_text': [
            {'plain_text': 'Fallback'},
          ],
        },
        'Source': {
          'select': {'name': 'Hugging Face'},
        },
        'Link': {'url': link},
        'Status': {
          'status': {'name': 'READ'},
        },
      },
    });

void main() {
  test('brief preserves paragraphs and rejects non-web sources', () {
    expect(fixture('a', '  ', link: 'javascript:foo').link, isNull);
    expect(fixture('a', '  ').summary, 'Fallback');
    expect(fixture('a', '  First\n\n\n\nSecond  ').summary, 'First\n\nSecond');
  });
  for (final (device, size, platform) in [
    ('phone', const Size(360, 792), TargetPlatform.android),
    ('iPad portrait', const Size(834, 1194), TargetPlatform.iOS),
    ('iPad landscape', const Size(1194, 834), TargetPlatform.iOS),
    ('iPad narrow window', const Size(320, 900), TargetPlatform.iOS),
  ]) {
    testWidgets(
      '$device brief opens source, renders inline and switches to email',
      (tester) async {
        tester.view.physicalSize = size * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        const title =
            'Kujirachan/Muse-Glimmer-1.5-30B-CHiPS-Abliterated-V2-GGUF';
        const url = 'https://huggingface.co/example/story?ref=news';
        final summary = 'A short story about a new model. ' * 22;
        Uri? opened;
        await tester.pumpWidget(
          MaterialApp(
            theme: narratorTheme().copyWith(platform: platform),
            home: NarratorScreen(
              loadBrief: (_) async => [
                fixture(title, summary, link: url),
                fixture('Next story', 'Second summary'),
              ],
              openLink: (url) async {
                opened = url;
                return true;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Studio'), findsNothing);
        await tester.tap(find.byIcon(Icons.open_in_new));
        await tester.pumpAndSettle();
        expect(opened, Uri.parse(url));
        expect(find.text('Listen'), findsNothing);
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        final body = find.text(summary.trim());
        expect(body, findsOneWidget);
        expect(
          tester.getTopLeft(body).dy -
              tester.getBottomLeft(find.text('Listen')).dy,
          lessThan(60),
        );
        expect(
          tester.getTopLeft(find.text('Next story')).dy -
              tester.getBottomLeft(body).dy,
          lessThan(100),
        );
        await tester.dragUntilVisible(
          find.text('Next story'),
          find.byType(ListView),
          const Offset(0, -300),
        );
        await tester.tap(find.text('Email News'));
        await tester.pumpAndSettle();
        expect(find.text('Check Gmail'), findsOneWidget);
        await tester.tap(find.text('AI Newsletters'));
        await tester.pumpAndSettle();
        expect(find.text('Load latest issues'), findsOneWidget);
      },
    );
  }
}
