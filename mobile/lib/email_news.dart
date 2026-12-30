import 'dart:async';

import 'package:enough_mail/enough_mail.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:material_ui/material_ui.dart';

import 'device_services.dart';
import 'narrator_theme.dart';
import 'speech.dart';

const _senders = {
  'superhumancode@news.codenewsletter.ai',
  'newsletters-noreply@linkedin.com',
  'algojan@prymallc.com',
  'stayingahead@mail.beehiiv.com',
  'raycfu@mail.beehiiv.com',
  'technology-newsletter@mail.beehiiv.com',
  'uncoverai@mail.beehiiv.com',
  'datadrivenvc@newsletter.datadrivenvc.io',
};
const _timeout = Duration(seconds: 20);
typedef _Newsletter = ({String sender, String subject, String body});

String _newsletterText(MimeMessage message) {
  final plainText = message.decodeTextPlainPart()?.trim();
  if (plainText != null && plainText.isNotEmpty) return plainText;

  final htmlText = message.decodeTextHtmlPart();
  if (htmlText == null) return '';

  final document = html.parse(htmlText);
  for (final tag in document.querySelectorAll('script, style, noscript')) {
    tag.remove();
  }
  for (final tag in document.querySelectorAll(
    'br, p, div, li, tr, h1, h2, h3',
  )) {
    tag.parentNode?.insertBefore(dom.Text('\n'), tag);
  }
  return document.body?.text.trim() ?? '';
}

Future<List<_Newsletter>> _fetchNewsletters() async {
  final address = await readCredential(gmailAddressName);
  final password = await readCredential(gmailAppPasswordName);
  if (address == null ||
      address.isEmpty ||
      password == null ||
      password.isEmpty) {
    throw const ServiceError(
      'Add your Gmail address and app password in Settings.',
    );
  }

  final client = ImapClient();
  try {
    await client.connectToServer('imap.gmail.com', 993, timeout: _timeout);
    try {
      await client
          .login(address, password.replaceAll(RegExp(r'\s+'), ''))
          .timeout(_timeout);
    } on ImapException {
      throw const ServiceError(
        'Gmail sign-in failed. Check your address and Google app password.',
      );
    }

    await client
        .examineMailbox(
          Mailbox(
            encodedName: 'INBOX',
            encodedPath: 'INBOX',
            pathSeparator: '/',
            flags: [],
          ),
        )
        .timeout(_timeout);

    final since = DateTime.now().toUtc().subtract(const Duration(days: 14));
    final candidates = <int>{};
    for (final sender in _senders) {
      final result = await client.uidSearchMessagesWithQuery(
        SearchQueryBuilder.from(sender, SearchQueryType.from, since: since),
        responseTimeout: _timeout,
      );
      candidates.addAll(result.matchingSequence?.toList() ?? []);
    }

    final ids = candidates.toList()..sort((a, b) => b.compareTo(a));
    final newsletters = <_Newsletter>[];
    final seenIds = <String>{};
    final seenBodies = <String>{};
    for (final id in ids) {
      final headers = await client.uidFetchMessagesByCriteria(
        '$id (BODY.PEEK[HEADER.FIELDS (FROM SUBJECT MESSAGE-ID)])',
        responseTimeout: _timeout,
      );
      final header = headers.messages.firstOrNull;
      final from = header?.from;
      if (header == null || from == null || from.length != 1) continue;

      final sender = from.single.email.toLowerCase();
      if (!_senders.contains(sender)) continue;
      if (sender == 'newsletters-noreply@linkedin.com' &&
          from.single.personalName?.trim().toLowerCase() !=
              'genai works via linkedin') {
        continue;
      }

      final messageId = header.decodeHeaderValue('message-id')?.trim() ?? '';
      if (messageId.isNotEmpty && seenIds.contains(messageId)) continue;

      final result = await client.uidFetchMessagesByCriteria(
        '$id (BODY.PEEK[])',
        responseTimeout: _timeout,
      );
      final message = result.messages.firstOrNull;
      if (message == null) continue;
      final body = _newsletterText(message);
      final fingerprint = body.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (fingerprint.isEmpty || !seenBodies.add(fingerprint)) continue;
      if (messageId.isNotEmpty) seenIds.add(messageId);
      newsletters.add((
        sender: sender,
        subject: header.decodeSubject() ?? '(no subject)',
        body: body,
      ));
      if (newsletters.length == 8) break;
    }
    return newsletters;
  } finally {
    if (client.isConnected) await client.disconnect();
  }
}

class EmailNewsScreen extends StatefulWidget {
  const EmailNewsScreen({required this.onOpenSettings, super.key});

  final Future<void> Function() onOpenSettings;

  @override
  State<EmailNewsScreen> createState() => _EmailNewsScreenState();
}

class _EmailNewsScreenState extends State<EmailNewsScreen> {
  Future<List<_Newsletter>>? newsletters;
  int refreshCount = 0;

  void refresh() => setState(() {
    refreshCount++;
    newsletters = _fetchNewsletters();
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<_Newsletter>>(
      future: newsletters,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState == ConnectionState.waiting;
        final error = snapshot.error;
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            NarratorHero(
              title: 'Email News',
              icon: Icons.mail_outline,
              child: OutlinedButton.icon(
                onPressed: loading ? null : refresh,
                icon: const Icon(Icons.refresh),
                label: Text(
                  newsletters == null ? 'Check Gmail' : 'Refresh newsletters',
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (loading)
              const NarratorPanel(
                child: Center(child: CircularProgressIndicator()),
              )
            else if (error != null)
              NarratorPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      error is ServiceError
                          ? error.message
                          : 'Could not load newsletters from Gmail. Try again.',
                    ),
                    TextButton(
                      onPressed: widget.onOpenSettings,
                      child: const Text('Connection settings'),
                    ),
                  ],
                ),
              )
            else if (snapshot.data case final items? when items.isNotEmpty)
              for (final (index, item) in items.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _NewsletterCard(
                    key: ValueKey((refreshCount, index)),
                    newsletter: item,
                  ),
                )
            else if (snapshot.hasData)
              const NarratorPanel(
                child: Text('No matching newsletters in the last 14 days.'),
              ),
          ],
        );
      },
    );
  }
}

class _NewsletterCard extends StatefulWidget {
  const _NewsletterCard({required this.newsletter, super.key});

  final _Newsletter newsletter;

  @override
  State<_NewsletterCard> createState() => _NewsletterCardState();
}

class _NewsletterCardState extends State<_NewsletterCard> {
  String? script;
  String? error;
  bool generating = false;

  Future<void> generate() async {
    setState(() {
      generating = true;
      error = null;
    });
    final item = widget.newsletter;
    try {
      final result = await generateEmailBrief(
        item.sender,
        item.subject,
        item.body,
      );
      if (mounted) setState(() => script = result);
    } catch (failure) {
      if (mounted) {
        setState(
          () => error = failure is ServiceError
              ? failure.message
              : 'Could not generate the brief. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => generating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return NarratorPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.newsletter.subject,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            widget.newsletter.sender,
            style: const TextStyle(color: narratorMuted),
          ),
          const SizedBox(height: 12),
          if (script case final result?) ...[
            SpeechButton(text: result, showTranscript: true),
          ] else
            FilledButton(
              onPressed: generating ? null : generate,
              child: Text(generating ? 'Generating…' : 'Generate brief'),
            ),
          if (error case final message?) ...[
            const SizedBox(height: 8),
            Text(
              message,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    );
  }
}
