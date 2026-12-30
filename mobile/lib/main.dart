import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'device_services.dart';
import 'email_news.dart';
import 'narrator_theme.dart';
import 'speech.dart';

const _readingStatuses = {
  'NOT YET': 'Not yet',
  'In Progress': 'In progress',
  'READ': 'Read',
  'NOT INTERESTED': 'Not interested',
};

void main() {
  runApp(const MyApp());
}

const _offlineSpeechPreview =
    kDebugMode && bool.fromEnvironment('NARRATOR_OFFLINE_SPEECH_PREVIEW');

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Narrator',
      theme: narratorTheme(),
      debugShowCheckedModeBanner: false,
      home: _offlineSpeechPreview
          ? Scaffold(
              appBar: AppBar(title: const Text('Offline speech preview')),
              body: const Center(
                child: SpeechButton(
                  showTranscript: true,
                  text: 'This is a test of offline narration.',
                  label: 'Test offline speech',
                ),
              ),
            )
          : const NarratorScreen(),
    );
  }
}

class NarratorScreen extends StatefulWidget {
  const NarratorScreen({super.key});

  @override
  State<NarratorScreen> createState() => _NarratorScreenState();
}

class _NarratorScreenState extends State<NarratorScreen> {
  final passage = TextEditingController();
  int selectedTab = 0;
  DateTime selectedDay = DateUtils.dateOnly(DateTime.now());
  Future<List<BriefStory>>? brief;
  final savedStatuses = <String, String>{};
  final savingStatuses = <String>{};
  String? script;
  String? rewriteError;
  bool rewriting = false;

  @override
  void initState() {
    super.initState();
    brief = fetchBrief(selectedDay);
  }

  @override
  void dispose() {
    passage.dispose();
    super.dispose();
  }

  Future<void> chooseDay() async {
    final day = await showDatePicker(
      context: context,
      initialDate: selectedDay,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (!mounted || day == null || day == selectedDay) return;
    setState(() {
      selectedDay = day;
      savedStatuses.clear();
      brief = fetchBrief(day);
    });
  }

  Future<void> openSettings() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const SettingsScreen()),
    );
    if (mounted && saved == true) {
      refreshBrief();
    }
  }

  Future<void> rewrite() async {
    final text = passage.text.trim();
    if (text.isEmpty) return;
    setState(() {
      rewriting = true;
      script = null;
      rewriteError = null;
    });
    try {
      final result = await rewriteForListening(text);
      if (mounted) setState(() => script = result);
    } catch (error) {
      if (mounted) {
        setState(() {
          rewriteError = error is ServiceError
              ? error.message
              : 'Could not reach NVIDIA or read its response. Try again.';
        });
      }
    } finally {
      if (mounted) setState(() => rewriting = false);
    }
  }

  void refreshBrief() {
    setState(() {
      savedStatuses.clear();
      brief = fetchBrief(selectedDay);
    });
  }

  Future<void> saveReadingStatus(BriefStory story, String status) async {
    if (savingStatuses.contains(story.id) ||
        status == (savedStatuses[story.id] ?? story.status)) {
      return;
    }

    setState(() => savingStatuses.add(story.id));
    try {
      final saved = await updateReadingStatus(story.id, status);
      if (mounted) setState(() => savedStatuses[story.id] = saved);
    } catch (error) {
      if (mounted) {
        final message = error is ServiceError
            ? error.message
            : 'Could not confirm the change. Refresh the brief to check the status.';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => savingStatuses.remove(story.id));
    }
  }

  Widget readingStatusMenu(BriefStory story) {
    final status = savedStatuses[story.id] ?? story.status;
    final saving = savingStatuses.contains(story.id);
    return PopupMenuButton<String>(
      tooltip: 'Change reading status',
      initialValue: status ?? 'NOT YET',
      enabled: !saving,
      onSelected: (value) => saveReadingStatus(story, value),
      itemBuilder: (context) => [
        for (final option in _readingStatuses.entries)
          PopupMenuItem(value: option.key, child: Text(option.value)),
      ],
      child: Chip(
        avatar: Icon(saving ? Icons.sync : Icons.expand_more, size: 18),
        label: Text(saving ? 'Saving…' : (_readingStatuses[status] ?? status ?? 'Not yet')),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: const Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: narratorMint,
                borderRadius: BorderRadius.all(Radius.circular(11)),
              ),
              child: Padding(
                padding: EdgeInsets.all(7),
                child: Icon(Icons.graphic_eq, size: 21, color: narratorBackground),
              ),
            ),
            SizedBox(width: 11),
            Text('Narrator', style: TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Settings',
            onPressed: savingStatuses.isEmpty ? openSettings : null,
            icon: const Icon(Icons.settings_outlined),
          ),
          const SizedBox(width: 10),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: selectedTab,
        onDestinationSelected: (index) {
          FocusManager.instance.primaryFocus?.unfocus();
          setState(() => selectedTab = index);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.article_outlined),
            selectedIcon: Icon(Icons.article),
            label: 'AI Brief',
          ),
          NavigationDestination(
            icon: Icon(Icons.mail_outline),
            selectedIcon: Icon(Icons.mail),
            label: 'Email News',
          ),
          NavigationDestination(
            icon: Icon(Icons.graphic_eq),
            selectedIcon: Icon(Icons.graphic_eq),
            label: 'Studio',
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: IndexedStack(
              index: selectedTab,
              sizing: StackFit.expand,
              children: [
                buildBrief(context),
                EmailNewsScreen(onOpenSettings: openSettings),
                buildStudio(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget buildBrief(BuildContext context) {
    final date = MaterialLocalizations.of(context).formatFullDate(selectedDay);
    return FutureBuilder<List<BriefStory>>(
      future: brief,
      builder: (context, snapshot) {
        final Widget content;
        if (snapshot.connectionState == ConnectionState.waiting) {
          content = const NarratorPanel(
            child: Center(child: CircularProgressIndicator()),
          );
        } else if (snapshot.hasError) {
          final error = snapshot.error;
          content = NarratorPanel(
            child: Text(
              error is ServiceError
                  ? error.message
                  : 'Could not load the brief. Check your connection and retry.',
            ),
          );
        } else if (snapshot.data case final stories? when stories.isNotEmpty) {
          content = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
                child: Text(
                  '${stories.length} ${stories.length == 1 ? 'story' : 'stories'}',
                  style: const TextStyle(color: narratorMuted, fontWeight: FontWeight.w600),
                ),
              ),
              for (final (index, story) in stories.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: NarratorPanel(
                    padding: EdgeInsets.zero,
                    child: ExpansionTile(
                      key: PageStorageKey(story.id),
                      shape: const Border(),
                      collapsedShape: const Border(),
                      leading: Text(
                        '${index + 1}'.padLeft(2, '0'),
                        style: const TextStyle(color: narratorMint, fontWeight: FontWeight.w700),
                      ),
                      title: Text(
                        story.title,
                        style: const TextStyle(fontSize: 17, height: 1.35, fontWeight: FontWeight.w600),
                      ),
                      subtitle: story.source.isEmpty
                          ? null
                          : Text(story.source, style: const TextStyle(color: narratorMuted)),
                      tilePadding: const EdgeInsets.symmetric(horizontal: 17, vertical: 8),
                      childrenPadding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        readingStatusMenu(story),
                        if (story.summary.isEmpty) const Text('No summary available.'),
                        SpeechButton(
                          text: story.summary.isEmpty ? story.title : story.summary,
                          showTranscript: story.summary.isNotEmpty,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        } else {
          content = const NarratorPanel(child: Text('No stories for this date.'));
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            NarratorHero(
              title: 'AI Brief',
              icon: Icons.article_outlined,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: savingStatuses.isEmpty ? chooseDay : null,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        alignment: Alignment.centerLeft,
                        side: const BorderSide(color: Color(0xff59776a)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.calendar_today_outlined, size: 17),
                          const SizedBox(width: 9),
                          Expanded(child: Text(date)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Refresh brief',
                    onPressed: savingStatuses.isEmpty ? refreshBrief : null,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            content,
          ],
        );
      },
    );
  }

  Widget buildStudio(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
      children: [
        const NarratorHero(
          title: 'Studio',
          icon: Icons.graphic_eq,
          child: Text(
            'Paste text to listen offline, or rewrite it with NVIDIA.',
            style: TextStyle(color: narratorMuted, height: 1.45, fontSize: 15),
          ),
        ),
        const SizedBox(height: 16),
        NarratorPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: passage,
                minLines: 5,
                maxLines: 12,
                decoration: const InputDecoration(labelText: 'Paste a passage'),
              ),
              const SizedBox(height: 14),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: passage,
                builder: (context, value, child) => Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: rewriting || value.text.trim().isEmpty ? null : rewrite,
                      icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: Text(rewriting ? 'Rewriting…' : 'Rewrite for listening'),
                    ),
                    SpeechButton(text: value.text),
                  ],
                ),
              ),
              if (rewriteError case final error?) ...[
                const SizedBox(height: 10),
                Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
            ],
          ),
        ),
        if (script case final result?) ...[
          const SizedBox(height: 16),
          NarratorPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Listening script', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 10),
                SpeechButton(text: result, showTranscript: true),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final fields = {
    nvidiaKeyName: TextEditingController(),
    notionKeyName: TextEditingController(),
    notionSourceName: TextEditingController(),
    gmailAddressName: TextEditingController(),
    gmailAppPasswordName: TextEditingController(),
  };
  bool busy = true;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      for (final entry in fields.entries) {
        final value = await readCredential(entry.key);
        if (!mounted) return;
        entry.value.text = value ?? '';
      }
    } catch (_) {
      if (mounted) error = 'Could not read the saved credentials.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    final values = fields.map((key, controller) => MapEntry(key, controller.text.trim()));
    setState(() {
      busy = true;
      error = null;
    });
    try {
      for (final entry in values.entries) {
        await saveCredential(entry.key, entry.value);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Could not save your credentials. Try again.';
        });
      }
    }
  }

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
        children: [
          NarratorPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Connections', style: Theme.of(context).textTheme.titleLarge),
                if (useSessionCredentials) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'Credentials entered here are cleared when you quit this preview.',
                    style: TextStyle(color: narratorMuted),
                  ),
                ],
                const SizedBox(height: 16),
                TextField(
                  controller: fields[nvidiaKeyName],
                  enabled: !busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'NVIDIA API key'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: fields[notionKeyName],
                  enabled: !busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'Notion integration token'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: fields[notionSourceName],
                  enabled: !busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'Notion data source ID'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: fields[gmailAddressName],
                  enabled: !busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'Gmail address'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: fields[gmailAppPasswordName],
                  enabled: !busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'Google app password'),
                ),
                const SizedBox(height: 16),
                if (error case final message?) Text(message),
                FilledButton(onPressed: busy ? null : save, child: const Text('Save')),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const NarratorPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Offline speech', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600)),
                SizedBox(height: 5),
                Text('KittenTTS Nano', style: TextStyle(color: narratorMuted)),
                SizedBox(height: 8),
                SpeechButton(
                  text: 'This is a test of offline narration.',
                  label: 'Test offline speech',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
