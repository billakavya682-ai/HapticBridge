import 'package:flutter/material.dart';

import '../data/stats.dart';
import '../haptics/pattern_library.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'lab/recognition_section.dart';
import 'learn_page.dart';

class InsightsPage extends StatefulWidget {
  const InsightsPage({super.key});

  @override
  State<InsightsPage> createState() => _InsightsPageState();
}

class _InsightsPageState extends State<InsightsPage> {
  final app = AppState.instance;
  String cloud = 'Cloud data not loaded';

  @override
  void initState() {
    super.initState();
    refreshCloud();
  }

  Future<void> refreshCloud() async {
    if (!app.firebaseReady) {
      if (mounted) {
        setState(() =>
            cloud = 'Firebase not available. Local insights are working.');
      }
      return;
    }
    if (mounted) setState(() => cloud = 'Checking Firebase...');
    try {
      await app.cloud.ensureSignedIn();
      final total = await app.cloud.cloudTotalPlays();
      if (!mounted) return;
      setState(() {
        cloud = total == null
            ? 'No cloud statistics uploaded yet.'
            : 'Cloud backup for this device: $total plays.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => cloud = 'Cloud unavailable. Local insights are working.');
    }
  }

  Future<void> confirmAndRun(
      String title, String body, Future<void> Function() action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Clear')),
        ],
      ),
    );
    if (ok == true) await action();
  }

  String itemLabel(String key) {
    final parts = key.split(':');
    if (parts.length != 2) return key;
    final category =
        RecognitionCategory.values.where((c) => c.key == parts[0]).firstOrNull;
    final pattern =
        parts[0] == 'pattern' ? HapticPatterns.byId(parts[1]) : null;
    final name =
        pattern?.name ?? '${parts[1][0].toUpperCase()}${parts[1].substring(1)}';
    return '${category?.label ?? parts[0]}: $name';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final rec = app.recognition;
        final quiz = app.quiz;
        final lessonIds = allLessonIds();
        final practised = lessonIds.where(app.lessons.contains).length;
        final avgMs = rec.averageResponseMs;
        final blocks = rec.blocks(10);

        return RefreshIndicator(
          onRefresh: refreshCloud,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(18),
            children: [
              const Heading(
                'Insights',
                'Real data recorded on this phone. Pull down to refresh cloud data.',
              ),
              if (!app.initialized)
                const Padding(
                  padding: EdgeInsets.all(30),
                  child: Center(child: CircularProgressIndicator()),
                )
              else ...[
                StatGrid(children: [
                  StatTile(
                    label: 'Recognition accuracy',
                    value: formatPercent(rec.total.accuracy),
                    icon: Icons.track_changes,
                    caption: rec.total.attempts == 0
                        ? 'No attempts yet'
                        : '${rec.total.correct} of ${rec.total.attempts} correct',
                  ),
                  StatTile(
                    label: 'Total haptic plays',
                    value: '${app.totalPlays}',
                    icon: Icons.vibration,
                  ),
                  StatTile(
                    label: 'Recognition attempts',
                    value: '${rec.total.attempts}',
                    icon: Icons.psychology,
                    caption: 'Correct: ${rec.total.correct}',
                  ),
                  StatTile(
                    label: 'Quiz attempts',
                    value: '${quiz.answers.attempts}',
                    icon: Icons.quiz_outlined,
                    caption: 'Correct: ${quiz.answers.correct} '
                        '(${formatPercent(quiz.answers.accuracy)})',
                  ),
                  StatTile(
                    label: 'Avg. response time',
                    value: avgMs == null
                        ? '–'
                        : '${(avgMs / 1000).toStringAsFixed(1)} s',
                    icon: Icons.timer_outlined,
                    caption: 'After the signal ends',
                  ),
                  StatTile(
                    label: 'Lessons practised',
                    value: '$practised/${lessonIds.length}',
                    icon: Icons.school_outlined,
                    caption: 'Mastered items: ${rec.masteredItems.length}',
                  ),
                ]),
                const SizedBox(height: 12),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('How accuracy is calculated',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 6),
                      Text(
                        rec.total.attempts == 0
                            ? 'Recognition Accuracy = (Correct Answers / Total '
                                'Attempts) × 100\nNo attempts recorded yet.'
                            : 'Recognition Accuracy = (Correct Answers / Total '
                                'Attempts) × 100\n= (${rec.total.correct} / '
                                '${rec.total.attempts}) × 100 = '
                                '${formatPercent(rec.total.accuracy)}',
                        style: const TextStyle(color: mutedText, height: 1.4),
                      ),
                    ],
                  ),
                ),
                const SectionTitle('Recognition by type'),
                if (rec.total.attempts == 0)
                  const EmptyState(
                    icon: Icons.psychology_outlined,
                    title: 'No recognition data yet',
                    message: 'Open Lab → Recognise, feel a signal and choose '
                        'its meaning. Results appear here.',
                  )
                else
                  AppCard(
                    child: Column(
                      children: [
                        for (final c in RecognitionCategory.values)
                          _bar(c.label, rec.categories[c.key]),
                      ],
                    ),
                  ),
                const SectionTitle('Recognition performance progress',
                    subtitle: 'Accuracy for each block of 10 answers, '
                        'oldest to newest.'),
                if (blocks.isEmpty)
                  EmptyState(
                    icon: Icons.show_chart,
                    title: 'Not enough answers yet',
                    message: 'Progress appears after 3 or more answers '
                        '(${rec.log.length} so far).',
                  )
                else
                  AppCard(child: _ProgressChart(blocks)),
                if (rec.items.isNotEmpty) ...[
                  const SectionTitle('Per-signal accuracy',
                      subtitle: 'Weakest first: practise the red ones in '
                          'Lab → Recognise.'),
                  AppCard(
                    child: Column(
                      children: [
                        for (final e in (rec.items.entries.toList()
                          ..sort((a, b) => (a.value.accuracy ?? 0)
                              .compareTo(b.value.accuracy ?? 0))))
                          _bar(itemLabel(e.key), e.value),
                      ],
                    ),
                  ),
                ],
                const SectionTitle('Current user profile'),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(app.profile.summary),
                      const SizedBox(height: 4),
                      Text(
                        'Environment: ${app.environment.label}\n'
                        'Device: ${app.capabilities.summary}\n'
                        '${app.learningExplanation}',
                        style: const TextStyle(color: mutedText, height: 1.4),
                      ),
                    ],
                  ),
                ),
                AppCard(
                  child: Row(
                    children: [
                      const Icon(Icons.cloud_outlined, color: purple),
                      const SizedBox(width: 10),
                      Expanded(child: Text(cloud)),
                    ],
                  ),
                ),
                SectionTitle(
                  'Recent Activity',
                  trailing: TextButton(
                    onPressed: app.history.isEmpty
                        ? null
                        : () => confirmAndRun(
                              'Clear local history?',
                              'This clears the activity list and play counter '
                                  'on this phone. Cloud records remain.',
                              app.clearHistory,
                            ),
                    child: const Text('Clear'),
                  ),
                ),
                if (app.history.isEmpty)
                  const EmptyState(
                    icon: Icons.history,
                    title: 'No activity yet',
                    message: 'Play a pattern to begin.',
                  )
                else
                  ...app.history.take(25).map(_historyTile),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: rec.total.attempts == 0 &&
                          quiz.answers.attempts == 0 &&
                          app.lessons.isEmpty
                      ? null
                      : () => confirmAndRun(
                            'Reset learning data?',
                            'Recognition results, quiz results and lesson '
                                'progress on this phone will be deleted.',
                            app.resetLearning,
                          ),
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('Reset learning data'),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Clearing only affects this device. Cloud records remain in '
                  'Firebase.',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _bar(String label, Tally? tally) {
    final accuracy = tally?.accuracy;
    final color = accuracy == null
        ? Colors.white24
        : accuracy >= 80
            ? successColor
            : accuracy >= 50
                ? warningColor
                : errorColor;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child:
                    Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              Text(
                tally == null || tally.attempts == 0
                    ? 'no data'
                    : '${formatPercent(accuracy)} '
                        '(${tally.correct}/${tally.attempts})',
                style: const TextStyle(color: mutedText, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 4),
          LinearProgressIndicator(
            // A tried-but-missed signal still shows a red sliver.
            value: accuracy == null
                ? 0
                : (accuracy / 100).clamp(0.03, 1.0).toDouble(),
            minHeight: 6,
            color: color,
            backgroundColor: Colors.white10,
            borderRadius: BorderRadius.circular(6),
          ),
        ],
      ),
    );
  }

  Widget _historyTile(String item) {
    final split = item.indexOf(' • ');
    String time = '';
    String text = item;
    if (split > 0) {
      final parsed = DateTime.tryParse(item.substring(0, split));
      text = item.substring(split + 3);
      if (parsed != null) {
        time = '${parsed.day.toString().padLeft(2, '0')}/'
            '${parsed.month.toString().padLeft(2, '0')} '
            '${parsed.hour.toString().padLeft(2, '0')}:'
            '${parsed.minute.toString().padLeft(2, '0')}';
      }
    }
    return Card(
      color: surface,
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.history, color: purple),
        title: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: time.isEmpty
            ? null
            : Text(time, style: const TextStyle(color: mutedText)),
      ),
    );
  }
}

/// Simple bar chart of accuracy per block (no chart package needed).
class _ProgressChart extends StatelessWidget {
  const _ProgressChart(this.values);

  final List<double> values;

  @override
  Widget build(BuildContext context) {
    final shown =
        values.length > 12 ? values.sublist(values.length - 12) : values;
    final first = values.length - shown.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 160,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < shown.length; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        FittedBox(
                          child: Text('${shown[i].round()}',
                              style: const TextStyle(
                                  fontSize: 10, color: mutedText)),
                        ),
                        const SizedBox(height: 2),
                        Container(
                          height: 100 * shown[i] / 100 + 2,
                          decoration: BoxDecoration(
                            color: purple,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(height: 2),
                        FittedBox(
                          child: Text('${first + i + 1}',
                              style: const TextStyle(
                                  fontSize: 10, color: Colors.white38)),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          values.length >= 2
              ? 'Change since first block: '
                  '${(values.last - values.first) >= 0 ? '+' : ''}'
                  '${(values.last - values.first).toStringAsFixed(0)} points'
              : 'Keep practising to see a trend.',
          style: const TextStyle(color: mutedText, fontSize: 12),
        ),
      ],
    );
  }
}
