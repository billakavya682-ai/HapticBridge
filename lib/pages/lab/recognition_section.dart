import 'dart:math';

import 'package:flutter/material.dart';

import '../../data/stats.dart';
import '../../haptics/haptic_lang.dart';
import '../../haptics/haptic_models.dart';
import '../../haptics/pattern_library.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/haptic_visuals.dart';

enum RecognitionCategory {
  pattern('pattern', 'Patterns', 'Which pattern did you feel?'),
  direction('direction', 'Direction', 'Which direction was signalled?'),
  urgency('urgency', 'Urgency', 'How urgent was the notification?'),
  distance('distance', 'Distance', 'How far away is the destination?');

  const RecognitionCategory(this.key, this.label, this.question);

  final String key;
  final String label;
  final String question;
}

class _Option {
  const _Option(this.id, this.label);
  final String id;
  final String label;
}

class _Question {
  const _Question({
    required this.category,
    required this.answerId,
    required this.options,
    required this.pattern,
    this.urgency,
  });

  final RecognitionCategory category;
  final String answerId;
  final List<_Option> options;
  final HapticPattern pattern;
  final Urgency? urgency;

  String labelOf(String id) =>
      options.firstWhere((o) => o.id == id, orElse: () => _Option(id, id)).label;
}

/// Haptic recognition experiment: feel a pattern without seeing it, choose
/// its meaning, and every answer is recorded for accuracy measurement.
class RecognitionSection extends StatefulWidget {
  const RecognitionSection({super.key});

  @override
  State<RecognitionSection> createState() => _RecognitionSectionState();
}

class _RecognitionSectionState extends State<RecognitionSection>
    with AutomaticKeepAliveClientMixin {
  final app = AppState.instance;
  final random = Random();

  RecognitionCategory category = RecognitionCategory.pattern;
  _Question? current;
  DateTime? firstPlayEnd;
  DateTime? firstPlayStart;
  int replays = 0;
  String? chosen;
  Tally session = const Tally.empty();

  @override
  bool get wantKeepAlive => true;

  _Question _newQuestion() {
    switch (category) {
      case RecognitionCategory.pattern:
        final answer =
            HapticPatterns.all[random.nextInt(HapticPatterns.all.length)];
        final others = [...HapticPatterns.all]
          ..remove(answer)
          ..shuffle(random);
        final options = [answer, ...others.take(3)]..shuffle(random);
        return _Question(
          category: category,
          answerId: answer.id,
          options: [for (final p in options) _Option(p.id, p.name)],
          pattern: answer,
        );
      case RecognitionCategory.direction:
        final dirs = [...HapticDirection.values]..shuffle(random);
        final options = dirs.take(4).toList();
        final answer = options[random.nextInt(options.length)];
        return _Question(
          category: category,
          answerId: answer.name,
          options: [for (final d in options) _Option(d.name, d.label)],
          pattern: HapticLang.semanticPattern(SemanticMessage(
            event: HapticEvent.navigation,
            urgency: Urgency.medium,
            direction: answer,
            distance: DistanceBand.medium,
          )),
          urgency: Urgency.medium,
        );
      case RecognitionCategory.urgency:
        final answer = Urgency.values[random.nextInt(Urgency.values.length)];
        return _Question(
          category: category,
          answerId: answer.name,
          options: [for (final u in Urgency.values) _Option(u.name, u.label)],
          pattern: HapticLang.semanticPattern(SemanticMessage(
            event: HapticEvent.notification,
            urgency: answer,
          )),
          // Played once with neutral intensity so only the code is tested.
          urgency: null,
        );
      case RecognitionCategory.distance:
        final answer =
            DistanceBand.values[random.nextInt(DistanceBand.values.length)];
        return _Question(
          category: category,
          answerId: answer.name,
          options: [
            for (final d in DistanceBand.values) _Option(d.name, d.label)
          ],
          pattern: HapticLang.semanticPattern(SemanticMessage(
            event: HapticEvent.navigation,
            urgency: Urgency.low,
            direction: HapticDirection.forward,
            distance: answer,
          )),
          urgency: Urgency.low,
        );
    }
  }

  RenderedHaptic _render(_Question q) =>
      app.render(q.pattern, urgency: q.urgency, repeats: 1);

  Future<void> playCurrent() async {
    current ??= _newQuestion();
    final q = current!;
    final rendered = _render(q);
    final outcome = await app.playRendered(
        rendered, 'Recognition test (${q.category.label})',
        log: false);
    if (!mounted) return;
    setState(() {
      if (firstPlayStart == null) {
        firstPlayStart = DateTime.now();
        firstPlayEnd =
            firstPlayStart!.add(Duration(milliseconds: rendered.totalMs));
      } else {
        replays++;
      }
    });
    showPlayOutcome(context, outcome);
  }

  Future<void> answer(String id) async {
    final q = current;
    if (q == null || chosen != null || firstPlayStart == null) return;
    final now = DateTime.now();
    var ms = now.difference(firstPlayEnd!).inMilliseconds;
    if (ms < 0) ms = now.difference(firstPlayStart!).inMilliseconds;
    final correct = id == q.answerId;
    setState(() {
      chosen = id;
      session = session.add(correct);
    });
    await app.recordRecognition(RecognitionEntry(
      time: now,
      category: q.category.key,
      item: q.answerId,
      answer: id,
      correct: correct,
      responseMs: ms,
    ));
  }

  Future<void> next() async {
    setState(() {
      current = _newQuestion();
      chosen = null;
      firstPlayStart = null;
      firstPlayEnd = null;
      replays = 0;
    });
    await playCurrent();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final q = current;
        final overall = app.recognition.total;
        final catTally = app.recognition.categories[category.key];
        return ListView(
          padding: const EdgeInsets.all(18),
          children: [
            const Heading('Recognition Experiment',
                'Feel a signal without looking, then choose its meaning.'),
            LabeledField(
              'Test type',
              ChoiceWrap<RecognitionCategory>(
                values: RecognitionCategory.values,
                selected: category,
                label: (c) => c.label,
                onSelected: (c) => setState(() {
                  category = c;
                  current = null;
                  chosen = null;
                  firstPlayStart = null;
                  firstPlayEnd = null;
                  replays = 0;
                }),
              ),
            ),
            StatGrid(children: [
              StatTile(
                label: 'This session',
                value: formatPercent(session.accuracy),
                icon: Icons.timer_outlined,
                caption: '${session.correct} / ${session.attempts} correct',
              ),
              StatTile(
                label: 'All-time accuracy',
                value: formatPercent(overall.accuracy),
                icon: Icons.analytics_outlined,
                caption: '${overall.correct} / ${overall.attempts} • '
                    '${category.label}: ${formatPercent(catTally?.accuracy)}',
              ),
            ]),
            const SizedBox(height: 12),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    q == null
                        ? 'Press play and pay attention to the vibration.'
                        : category.question,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Tip: hold the phone in your hand. The answer is hidden '
                    'until you choose.',
                    style: TextStyle(color: mutedText, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: playCurrent,
                    icon: Icon(firstPlayStart == null
                        ? Icons.play_arrow
                        : Icons.replay),
                    label: Text(firstPlayStart == null
                        ? 'Play signal'
                        : 'Replay ($replays)'),
                  ),
                  if (q != null && firstPlayStart != null) ...[
                    const SizedBox(height: 10),
                    for (final o in q.options) _option(q, o),
                  ],
                  if (q != null && chosen != null) ...[
                    InfoBanner(
                      icon: chosen == q.answerId
                          ? Icons.check_circle
                          : Icons.cancel,
                      color:
                          chosen == q.answerId ? successColor : errorColor,
                      text: chosen == q.answerId
                          ? 'Correct! It was "${q.labelOf(q.answerId)}".'
                          : 'Not quite: you chose "${q.labelOf(chosen!)}", '
                              'it was "${q.labelOf(q.answerId)}".',
                    ),
                    Text('What you felt: ${q.pattern.meaning}',
                        style: const TextStyle(color: mutedText)),
                    const SizedBox(height: 6),
                    SymbolText(q.pattern.symbols),
                    const SizedBox(height: 6),
                    PatternTimeline(_render(q), height: 40),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: next,
                      icon: const Icon(Icons.skip_next),
                      label: const Text('Next signal'),
                    ),
                  ],
                ],
              ),
            ),
            const InfoBanner(
              text: 'Recognition Accuracy = (Correct Answers / Total Attempts) '
                  '× 100. Every answer and its response time is stored on '
                  'this phone and shown in Insights.',
            ),
          ],
        );
      },
    );
  }

  Widget _option(_Question q, _Option o) {
    Color? color;
    if (chosen != null) {
      if (o.id == q.answerId) {
        color = successColor.withValues(alpha: .22);
      } else if (o.id == chosen) {
        color = errorColor.withValues(alpha: .2);
      }
    }
    return Card(
      color: color ?? surfaceHigh,
      child: ListTile(
        title: Text(o.label),
        onTap: chosen == null ? () => answer(o.id) : null,
      ),
    );
  }
}
