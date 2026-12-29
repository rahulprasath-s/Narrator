import 'package:material_ui/material_ui.dart';

import 'device_services.dart';
import 'speech.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Narrator',
      theme: ThemeData.dark(),
      home: const NarratorScreen(),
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
  DateTime selectedDay = DateUtils.dateOnly(DateTime.now());
  Future<List<BriefStory>>? brief;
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
      brief = fetchBrief(day);
    });
  }

  Future<void> openSettings() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const SettingsScreen()),
    );
    if (mounted && saved == true) {
      setState(() => brief = fetchBrief(selectedDay));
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

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Narrator'),
          actions: [
            IconButton(
              tooltip: 'Settings',
              onPressed: openSettings,
              icon: const Icon(Icons.settings),
            ),
          ],
          bottom: const TabBar(tabs: [Tab(text: 'AI Brief'), Tab(text: 'Studio')]),
        ),
        body: TabBarView(
          children: [
            Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed: chooseDay,
                      icon: const Icon(Icons.calendar_today),
                      label: Text(MaterialLocalizations.of(context).formatFullDate(selectedDay)),
                    ),
                    IconButton(
                      tooltip: 'Refresh brief',
                      onPressed: () => setState(() => brief = fetchBrief(selectedDay)),
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
                Expanded(
                  child: FutureBuilder<List<BriefStory>>(
                    future: brief,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snapshot.hasError) {
                        final error = snapshot.error;
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(error is ServiceError ? error.message : 'Could not load the brief. Check your connection and retry.'),
                          ),
                        );
                      }
                      final stories = snapshot.data ?? [];
                      if (stories.isEmpty) {
                        return const Center(child: Text('No stories for this date.'));
                      }
                      return ListView.builder(
                        key: ValueKey(selectedDay),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        itemCount: stories.length,
                        itemBuilder: (context, index) {
                          final story = stories[index];
                          return ExpansionTile(
                            title: Text(story.title),
                            subtitle: story.source.isEmpty ? null : Text(story.source),
                            expandedCrossAxisAlignment: CrossAxisAlignment.start,
                            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                            children: [
                              Text(story.summary.isEmpty ? 'No summary available.' : story.summary),
                              SpeechButton(text: story.summary.isEmpty ? story.title : story.summary),
                            ],
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
            ListView(
              padding: const EdgeInsets.all(20),
              children: [
                TextField(
                  controller: passage,
                  minLines: 5,
                  maxLines: 12,
                  decoration: const InputDecoration(labelText: 'Paste a passage'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    FilledButton(
                      onPressed: rewriting ? null : rewrite,
                      child: Text(rewriting ? 'Rewriting…' : 'Rewrite for listening'),
                    ),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: passage,
                      builder: (context, value, child) => SpeechButton(text: value.text),
                    ),
                  ],
                ),
                if (rewriteError case final error?) Text(error),
                if (script case final result?) ...[
                  const SizedBox(height: 16),
                  SelectableText(result),
                  Align(alignment: Alignment.centerLeft, child: SpeechButton(text: result)),
                ],
              ],
            ),
          ],
        ),
      ),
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
        final value = await credentials.read(key: entry.key);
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
        if (entry.value.isEmpty) {
          await credentials.delete(key: entry.key);
        } else {
          await credentials.write(key: entry.key, value: entry.value);
        }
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
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            controller: fields[nvidiaKeyName],
            enabled: !busy,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'NVIDIA API key'),
          ),
          TextField(
            controller: fields[notionKeyName],
            enabled: !busy,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Read-only Notion integration token'),
          ),
          TextField(
            controller: fields[notionSourceName],
            enabled: !busy,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Notion data source ID'),
          ),
          const SizedBox(height: 16),
          if (error case final message?) Text(message),
          FilledButton(onPressed: busy ? null : save, child: const Text('Save')),
        ],
      ),
    );
  }
}
