import 'package:flutter_test/flutter_test.dart';
import 'package:narrator_mobile/publications.dart';

void main() {
  test('public editions handle XML, previews and offline archives independently', () async {
    final story = 'A news story. ' * 18;
    final issues = await loadEditions((url) async {
      if (url.host == 'rss.beehiiv.com') {
        return '<rss xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel><item><title>News</title><link>https://www.theneurondaily.com/p/test</link><content:encoded><![CDATA[<p>$story</p>]]></content:encoded></item></channel></rss>';
      }
      if (url.path == '/feed') {
        return '<rss><channel><item><title>News</title><link>https://www.therundown.ai/articles/news</link><description>Preview</description></item></channel></rss>';
      }
      if (url.path == '/ai/archives') {
        return '<a href="/ai/2027-01-01">First</a>';
      }
      if (url.path == '/ai/2027-01-01') {
        return '<h2>Title</h2><article>$story</article>';
      }
      throw const FormatException();
    });
    expect(issues[0].body, story.trim());
    expect(issues[1].preview, 'Preview');
    expect(issues[1].body, isEmpty);
    expect(issues[2].subject, 'Latest issue unavailable');
    expect(issues[3].body, story.trim());
  });
}
