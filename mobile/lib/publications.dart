import 'dart:convert';
import 'dart:isolate';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

typedef Edition = ({
  String sender,
  String subject,
  String body,
  Uri url,
  String preview,
});
const _sources = {
  'TLDR AI': ('https://tldr.tech/ai/archives', ''),
  'The Rundown AI': (
    'https://www.therundown.ai/articles',
    'https://www.therundown.ai/feed',
  ),
  'Superhuman AI': ('https://www.superhuman.ai/archive', ''),
  'The Neuron': (
    'https://www.theneurondaily.com/archive',
    'https://rss.beehiiv.com/feeds/N4eCstxvgX.xml',
  ),
};

Future<String> _download(Uri url) async {
  final client = http.Client();
  try {
    final response = await client.send(
      http.Request('GET', url)..followRedirects = false,
    );
    if (response.statusCode != 200) throw const FormatException();
    final data = <int>[];
    await for (final bytes in response.stream) {
      if (data.length + bytes.length > 3000000) throw const FormatException();
      data.addAll(bytes);
    }
    return utf8.decode(data, allowMalformed: true);
  } finally {
    client.close();
  }
}

String _clean(String raw, String selector) {
  final doc = html.parse(raw);
  for (final el in doc.querySelectorAll('script,style,noscript')) {
    el.remove();
  }
  return doc
      .querySelectorAll(selector)
      .map((el) => el.text)
      .join(' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

Future<List<Edition>> fetchEditions() =>
    Isolate.run(() => loadEditions(_download));

Future<List<Edition>> loadEditions(Future<String> Function(Uri) fetch) {
  return Future.wait(
    _sources.entries.map((entry) async {
      final sender = entry.key;
      final archive = Uri.parse(entry.value.$1);
      final feed = entry.value.$2;
      final rundown = sender == 'The Rundown AI';
      final tldr = sender == 'TLDR AI';
      final pattern = RegExp(
        tldr
            ? r'^/ai/\d{4}-\d{2}-\d{2}$'
            : rundown
            ? r'^/articles/[\w-]+/?$'
            : r'^/p/[\w-]+/?$',
      );
      try {
        final raw = await fetch(feed.isEmpty ? archive : Uri.parse(feed))
            .timeout(const Duration(seconds: 12));
        late Uri url;
        late String subject;
        String body = '', preview = '';
        if (feed.isNotEmpty) {
          final item = XmlDocument.parse(raw).findAllElements('item').first;
          String field(String key) =>
              item.getElement(key)?.innerText.trim() ?? '';
          final link = field('link');
          if (!link.startsWith(archive.origin) ||
              !pattern.hasMatch(link.substring(archive.origin.length))) {
            throw const FormatException();
          }
          url = Uri.parse(link);
          subject = field('title');
          preview = field('description');
          if (!rundown) body = _clean(field('content:encoded'), 'body');
        } else {
          final path = html
              .parse(raw)
              .querySelectorAll('a[href]')
              .map((e) => e.attributes['href']!)
              .firstWhere(pattern.hasMatch);
          url = archive.resolve(path);
          final issue = await fetch(url).timeout(const Duration(seconds: 12));
          final doc = html.parse(issue);
          subject = doc.querySelector(tldr ? 'h2' : 'h1')?.text.trim() ?? '';
          body = _clean(issue, tldr ? 'article' : '#content-blocks');
        }
        if (subject.isEmpty || (!rundown && body.length < 150)) {
          throw const FormatException();
        }
        return (
          sender: sender,
          subject: subject,
          body: body.length > 32000 ? body.substring(0, 32000) : body,
          url: url,
          preview: preview,
        );
      } catch (_) {
        return (
          sender: sender,
          subject: 'Latest issue unavailable',
          body: '',
          url: archive,
          preview: 'Open the archive and paste the issue text below.',
        );
      }
    }),
  );
}
