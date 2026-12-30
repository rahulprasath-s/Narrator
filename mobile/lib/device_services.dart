import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

const _keychain = FlutterSecureStorage(
  mOptions: MacOsOptions(usesDataProtectionKeychain: false),
);
final useSessionCredentials =
    kDebugMode &&
    defaultTargetPlatform == TargetPlatform.macOS &&
    const bool.fromEnvironment('NARRATOR_SESSION_CREDENTIALS');
final _sessionCredentials = <String, String>{};

Future<String?> readCredential(String key) async =>
    useSessionCredentials ? _sessionCredentials[key] : _keychain.read(key: key);

Future<void> saveCredential(String key, String value) async {
  if (useSessionCredentials) {
    if (value.isEmpty) {
      _sessionCredentials.remove(key);
    } else {
      _sessionCredentials[key] = value;
    }
  } else if (value.isEmpty) {
    await _keychain.delete(key: key);
  } else {
    await _keychain.write(key: key, value: value);
  }
}

const nvidiaKeyName = 'nvidia_api_key';
const notionKeyName = 'notion_api_key';
const notionSourceName = 'notion_news_data_source_id';
const gmailAddressName = 'gmail_address';
const gmailAppPasswordName = 'gmail_app_password';

typedef BriefStory = ({
  String id,
  int rank,
  String title,
  String source,
  Uri? link,
  String summary,
  String? status,
});

class ServiceError implements Exception {
  const ServiceError(this.message);

  final String message;

  @override
  String toString() => message;
}

Future<Map<String, dynamic>> _request(
  Uri uri,
  String key,
  Map<String, dynamic> body, {
  required String service,
  required Duration timeout,
  String method = 'POST',
  Map<String, String> headers = const {},
}) async {
  final client = http.Client();
  try {
    final request = http.Request(method, uri)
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
      final hint = switch ((method, response.statusCode)) {
        ('PATCH', 403) =>
          'Enable Update content for your Narrator connection in Notion.',
        ('PATCH', 400) => 'Check that this status option exists in Notion.',
        (_, 401 || 403) => 'Check the key and its permissions.',
        (_, 404) => 'Check that your key has access to the selected resource.',
        (_, 429) => 'Wait briefly and try again.',
        _ => 'Try again in a moment.',
      };
      throw ServiceError(
        '$service returned HTTP ${response.statusCode}. $hint',
      );
    }

    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  } finally {
    client.close();
  }
}

Future<String> generateEmailBrief(
  String sender,
  String subject,
  String body,
) async {
  final source = jsonEncode([
    {'sender': sender, 'subject': subject, 'body': body},
  ]);
  if (source.length > 40000) {
    throw const ServiceError('This newsletter is too long to summarize.');
  }
  final key = await readCredential(nvidiaKeyName);
  if (key == null || key.isEmpty) {
    throw const ServiceError('Add your NVIDIA API key in Settings.');
  }

  final instructions = await rootBundle.loadString(
    'assets/email_news_prompt.txt',
  );
  final data = await _request(
    Uri.https('integrate.api.nvidia.com', '/v1/chat/completions'),
    key,
    {
      'model': 'nvidia/nemotron-3.5-super-vl-120b-a12b',
      'messages': [
        {'role': 'system', 'content': instructions},
        {'role': 'user', 'content': source},
      ],
      'temperature': 0.1,
      'max_tokens': 1200,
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
  return parts
      .map((part) => (part as Map)['plain_text'] as String? ?? '')
      .join();
}

String? _notionStatus(Map properties) =>
    ((properties['Status'] as Map?)?['status'] as Map?)?['name'] as String?;

const _notionHeaders = {'Notion-Version': '2026-03-11'};

Future<String> updateReadingStatus(String pageId, String status) async {
  final key = await readCredential(notionKeyName);
  if (key == null || key.isEmpty) {
    throw const ServiceError('Add your Notion connection in Settings.');
  }
  final page = await _request(
    Uri(
      scheme: 'https',
      host: 'api.notion.com',
      pathSegments: ['v1', 'pages', pageId],
    ),
    key,
    {
      'properties': {
        'Status': {
          'status': {'name': status},
        },
      },
    },
    method: 'PATCH',
    service: 'Notion',
    timeout: const Duration(seconds: 20),
    headers: _notionHeaders,
  );
  final saved = _notionStatus(page['properties'] as Map);
  if (saved == null) {
    throw const ServiceError(
      'Notion did not confirm the status. Refresh the brief to check it.',
    );
  }
  return saved;
}

Future<List<BriefStory>> fetchBrief(DateTime day) async {
  final key = await readCredential(notionKeyName);
  final source = await readCredential(notionSourceName);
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
    final data = await _request(
      uri,
      key,
      {
        'page_size': 100,
        'start_cursor': ?cursor,
        'filter': {
          'and': [
            {
              'property': 'Date',
              'date': {'equals': date},
            },
            {
              'property': 'Type',
              'select': {'equals': 'NEWS'},
            },
          ],
        },
      },
      service: 'Notion',
      timeout: const Duration(seconds: 20),
      headers: _notionHeaders,
    );

    for (final page in data['results'] as List) {
      stories.add(parseBriefStory(page as Map));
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

BriefStory parseBriefStory(Map page) {
  final properties = page['properties'] as Map;
  final rank = RegExp(r'\d+')
      .stringMatch(_notionText(properties['Rank'] as Map?, 'rich_text'));
  final summary = _notionText(properties['Summary'] as Map?, 'rich_text');
  final link = Uri.tryParse(
    ((properties['Link'] as Map?)?['url'] as String? ?? '').trim(),
  );
  return (
    id: page['id'] as String,
    rank: int.tryParse(rank ?? '') ?? 999,
    title: _notionText(properties['Title'] as Map?, 'title'),
    source:
        ((properties['Source'] as Map?)?['select'] as Map?)?['name']
            as String? ??
        '',
    link:
        link != null &&
            (link.scheme == 'https' || link.scheme == 'http') &&
            link.host.isNotEmpty &&
            link.userInfo.isEmpty
        ? link
        : null,
    summary:
        (summary.trim().isEmpty
                ? _notionText(properties['Description'] as Map?, 'rich_text')
                : summary)
            .trim()
            .replaceAll(RegExp(r'\n(?:[ \t\r]*\n)+'), '\n\n'),
    status: _notionStatus(properties),
  );
}
