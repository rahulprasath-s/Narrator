import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

const credentials = FlutterSecureStorage();
const nvidiaKeyName = 'nvidia_api_key';
const notionKeyName = 'notion_api_key';
const notionSourceName = 'notion_news_data_source_id';

typedef BriefStory = ({int rank, String title, String source, String summary});

class ServiceError implements Exception {
  const ServiceError(this.message);

  final String message;

  @override
  String toString() => message;
}

Future<Map<String, dynamic>> _post(
  Uri uri,
  String key,
  Map<String, dynamic> body, {
  required String service,
  required Duration timeout,
  Map<String, String> headers = const {},
}) async {
  final client = http.Client();
  try {
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..headers.addAll({
        'Authorization': 'Bearer $key',
        'Content-Type': 'application/json',
        ...headers,
      })
      ..body = jsonEncode(body);
    final response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(timeout);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final hint = switch (response.statusCode) {
        401 || 403 => 'Check the key and its permissions.',
        404 => 'Check that your key has access to the selected resource.',
        429 => 'Wait briefly and try again.',
        _ => 'Try again in a moment.',
      };
      throw ServiceError('$service returned HTTP ${response.statusCode}. $hint');
    }

    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  } finally {
    client.close();
  }
}

Future<String> rewriteForListening(String text) async {
  final key = await credentials.read(key: nvidiaKeyName);
  if (key == null || key.isEmpty) {
    throw const ServiceError('Add your NVIDIA API key in Settings.');
  }

  final instructions = await rootBundle.loadString('assets/studio_prompt.txt');
  final data = await _post(
    Uri.https('integrate.api.nvidia.com', '/v1/chat/completions'),
    key,
    {
      'model': 'nvidia/nemotron-3.5-super-vl-120b-a12b',
      'messages': [
        {'role': 'system', 'content': instructions},
        {'role': 'user', 'content': text},
      ],
      'temperature': 0.1,
      'max_tokens': 4096,
      'stream': false,
      'chat_template_kwargs': {'enable_thinking': false},
    },
    service: 'NVIDIA NIM',
    timeout: const Duration(seconds: 75),
  );

  final choices = data['choices'] as List?;
  if (choices == null || choices.isEmpty) {
    throw const ServiceError('NVIDIA returned no script.');
  }
  final choice = choices.first as Map<String, dynamic>;
  if (choice['finish_reason'] == 'length') {
    throw const ServiceError('The script was cut off. Try a shorter passage.');
  }
  final script = ((choice['message'] as Map?)?['content'] as String?)?.trim();
  if (script == null || script.isEmpty) {
    throw const ServiceError('NVIDIA returned an empty script.');
  }
  return script;
}

String _notionText(Map? property, String type) {
  final parts = property?[type] as List? ?? const [];
  return parts.map((part) => (part as Map)['plain_text'] as String? ?? '').join();
}

Future<List<BriefStory>> fetchBrief(DateTime day) async {
  final key = await credentials.read(key: notionKeyName);
  final source = await credentials.read(key: notionSourceName);
  if (key == null || key.isEmpty || source == null || source.isEmpty) {
    throw const ServiceError('Add your Notion connection in Settings.');
  }

  final date = day.toIso8601String().split('T').first;
  final uri = Uri(
    scheme: 'https',
    host: 'api.notion.com',
    pathSegments: ['v1', 'data_sources', source, 'query'],
  );
  final stories = <BriefStory>[];
  String? cursor;

  do {
    final data = await _post(
      uri,
      key,
      {
        'page_size': 100,
        if (cursor != null) 'start_cursor': cursor,
        'filter': {
          'and': [
            {'property': 'Date', 'date': {'equals': date}},
            {'property': 'Type', 'select': {'equals': 'NEWS'}},
          ],
        },
      },
      service: 'Notion',
      timeout: const Duration(seconds: 20),
      headers: {'Notion-Version': '2026-03-11'},
    );

    for (final page in data['results'] as List) {
      final properties = page['properties'] as Map;
      final rank = RegExp(r'\d+').stringMatch(_notionText(properties['Rank'] as Map?, 'rich_text'));
      final summary = _notionText(properties['Summary'] as Map?, 'rich_text');
      stories.add((
        rank: int.tryParse(rank ?? '') ?? 999,
        title: _notionText(properties['Title'] as Map?, 'title'),
        source: ((properties['Source'] as Map?)?['select'] as Map?)?['name'] as String? ?? '',
        summary: summary.trim().isEmpty
            ? _notionText(properties['Description'] as Map?, 'rich_text')
            : summary,
      ));
    }

    final next = data['next_cursor'] as String?;
    if (data['has_more'] == true && (next == null || next == cursor)) {
      throw const ServiceError('Notion returned an incomplete brief.');
    }
    cursor = data['has_more'] == true ? next : null;
  } while (cursor != null);

  stories.sort((a, b) => a.rank.compareTo(b.rank));
  return stories.take(10).toList();
}
