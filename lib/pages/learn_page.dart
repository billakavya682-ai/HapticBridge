import 'package:flutter/material.dart';

import '../haptics/haptic_lang.dart';
import '../haptics/haptic_models.dart';
import '../haptics/pattern_library.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class QuizQuestion {
  const QuizQuestion(this.question, this.options, this.correct, this.why);

  final String question;
  final List<String> options;
  final int correct;
  final String why;
}

/// All lesson ids, used for learning progress.
List<String> allLessonIds() => [
      for (final p in HapticPatterns.all) 'pattern:${p.id}',
      'grammar:event',
      'grammar:urgency',
      'grammar:direction',
      'grammar:distance',
      'grammar:confirm',
      'text:letters',
      'text:numbers',
    ];

class LearnPage extends StatefulWidget {
  const LearnPage({super.key});

  @override
  State<LearnPage> createState() => _LearnPageState();
}

class _LearnPageState extends State<LearnPage> {
  final app = AppState.instance;

  int question = 0;
  int score = 0;
  int? selected;
  bool answered = false;
  String? letterInfo;

  static const questions = [
    QuizQuestion(
      'In HapticLang, what does ONE LONG pulse at the start of a message mean?',
      ['A notification', 'A navigation instruction', 'An error'],
      1,
      'The first field is the event. Navigation = one long pulse.',
    ),
    QuizQuestion(
      'Which direction is THREE short pulses?',
      ['Turn left', 'Turn right', 'Go forward'],
      1,
      'Left = two short, right = three short, forward = one long.',
    ),
    QuizQuestion(
      'How is distance communicated?',
      [
        'By tempo: slow taps = far, rapid taps = near',
        'By the number of long pulses',
        'It is not communicated'
      ],
      0,
      'Distance works like a parking sensor: the closer, the faster.',
    ),
    QuizQuestion(
      'What does a rapid burst of five short taps in the urgency field mean?',
      ['Low urgency', 'High urgency', 'Emergency'],
      2,
      'Low = 1 tap, Medium = 2, High = 3, Emergency = rapid burst of 5.',
    ),
    QuizQuestion(
      'What happens in a NOISY environment?',
      [
        'Pulses get shorter and softer',
        'Pulses get longer, stronger and repeat once more',
        'Nothing changes'
      ],
      1,
      'Noisy mode makes pulses 30% longer, maximum intensity, +1 repetition.',
    ),
    QuizQuestion(
      'Your phone has no amplitude control. How is strength shown?',
      ['It cannot be shown at all', 'By pulse length', 'By sound'],
      1,
      'Without amplitude control the engine emulates intensity with duration.',
    ),
    QuizQuestion(
      'In text mode, what is the letter A?',
      ['00001 (four short, one long)', '11111', '10000'],
      0,
      'Letters are their alphabet position in 5 bits: A = 1 = 00001.',
    ),
    QuizQuestion(
      'Which pattern means "Success / confirmed"?',
      ['Long-short-long', 'Short-short-long', 'Six rapid taps then three long'],
      1,
      'Success = short-short-long. Long-short-long is warning; the burst is emergency.',
    ),
  ];

  Future<void> choose(int value) async {
    if (answered) return;
    final correct = value == questions[question].correct;
    setState(() {
      selected = value;
      answered = true;
      if (correct) score++;
    });
    await app.recordQuizAnswer(correct);
    if (question == questions.length - 1) {
      await app.recordQuizRun(score, questions.length);
    }
  }

  void next() {
    setState(() {
      if (question < questions.length - 1) {
        question++;
      } else {
        question = 0;
        score = 0;
      }

      selected = null;
      answered = false;
    });
  }

  Future<void> playLesson(HapticPattern pattern, String lessonId,
      {Urgency? urgency}) async {
    final outcome =
        await app.play(pattern, 'Lesson: ${pattern.name}', urgency: urgency);
    await app.markLesson(lessonId);
    if (mounted) showPlayOutcome(context, outcome);
  }

  Widget lesson(HapticPattern pattern) {
    final done = app.lessons.contains('pattern:${pattern.id}');
    return Card(
      color: surface,
      child: ListTile(
        leading: Icon(done ? Icons.check_circle : Icons.circle_outlined,
            color: done ? successColor : Colors.white38),
        title: Text(pattern.name),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SymbolText(pattern.symbols, size: 13),
              Text(pattern.meaning),
            ],
          ),
        ),
        trailing: IconButton(
          tooltip: 'Play',
          icon: const Icon(Icons.vibration, color: purple),
          onPressed: () => playLesson(pattern, 'pattern:${pattern.id}'),
        ),
      ),
    );
  }

  Widget grammarRow(String lessonId, String value, String symbols, String feel,
      {double intraGap = 1}) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(value),
      subtitle: Text(feel, style: const TextStyle(color: mutedText)),
      leading: SizedBox(
        width: 96,
        child: Align(
          alignment: Alignment.centerLeft,
          child: SymbolText(symbols, size: 13),
        ),
      ),
      trailing: IconButton(
        icon: const Icon(Icons.play_circle_outline, color: purple),
        onPressed: () => playLesson(
          HapticPatterns.field(lessonId, value, symbols, intraGap: intraGap),
          lessonId,
        ),
      ),
    );
  }

  Widget grammarCard(String title, String lessonId, List<Widget> rows) {
    final done = app.lessons.contains(lessonId);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(done ? Icons.check_circle : Icons.circle_outlined,
                  size: 18, color: done ? successColor : Colors.white38),
              const SizedBox(width: 8),
              Expanded(
                child: Text(title,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          ...rows,
        ],
      ),
    );
  }

  Future<void> playCharacter(String char) async {
    final code = HapticLang.encode(char);
    final pattern = HapticLang.textPattern(code, label: 'Letter $char');
    final isDigit = RegExp(r'[0-9]').hasMatch(char);
    setState(() => letterInfo = '$char = $code  →  '
        '${HapticLang.pretty(HapticLang.textTokenSymbols(code))}');
    final outcome =
        await app.play(pattern, 'Lesson: character $char', repeats: 1);
    await app.markLesson(isDigit ? 'text:numbers' : 'text:letters');
    if (mounted) showPlayOutcome(context, outcome);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final ids = allLessonIds();
        final practised = ids.where(app.lessons.contains).length;
        final q = questions[question];
        return ListView(
          padding: const EdgeInsets.all(18),
          children: [
            const Heading(
              'Learn HapticLang',
              'Feel each signal, learn the grammar, then test yourself.',
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Your learning progress',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: practised / ids.length,
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Lessons practised: $practised / ${ids.length}\n'
                    'Quiz answers: ${app.quiz.answers.correct} correct of '
                    '${app.quiz.answers.attempts}'
                    '${app.quiz.bestTotal > 0 ? ' • best run ${app.quiz.bestScore}/${app.quiz.bestTotal}' : ''}\n'
                    'Recognition accuracy: ${formatPercent(app.recognition.total.accuracy)}'
                    ' (${app.recognition.total.attempts} attempts)',
                    style: const TextStyle(color: mutedText, height: 1.4),
                  ),
                ],
              ),
            ),
            const SectionTitle('1. Pattern vocabulary',
                subtitle: '• = short pulse, ▬ = long pulse'),
            for (final p in HapticPatterns.all) lesson(p),
            const SectionTitle('2. HapticLang message grammar',
                subtitle: 'A message is a sequence of fields separated by '
                    'pauses: Event → Urgency → Direction → Distance → Confirm.'),
            grammarCard('Field 1 – Event', 'grammar:event', [
              for (final e in HapticEvent.values)
                grammarRow('grammar:event', e.label, e.symbols, e.feel),
            ]),
            grammarCard('Field 2 – Urgency', 'grammar:urgency', [
              for (final u in Urgency.values)
                grammarRow('grammar:urgency', u.label, u.symbols, u.feel,
                    intraGap: u.intraGap),
            ]),
            grammarCard(
                'Field 3 – Direction (navigation only)', 'grammar:direction', [
              for (final d in HapticDirection.values)
                grammarRow('grammar:direction', d.label, d.symbols, d.feel),
            ]),
            grammarCard(
                'Field 4 – Distance (navigation only)', 'grammar:distance', [
              for (final d in DistanceBand.values)
                grammarRow('grammar:distance', '${d.label} (${d.range})',
                    DistanceBand.symbols, d.feel,
                    intraGap: d.gapUnits),
            ]),
            grammarCard(
                'Field 5 – Confirmation (optional)', 'grammar:confirm', [
              grammarRow('grammar:confirm', 'Confirmed', '..',
                  'Quick double tap at the end'),
            ]),
            const InfoBanner(
              text: 'Urgency also changes the whole message: higher urgency '
                  'is stronger, snappier and repeated (High 2×, Emergency 3×).',
            ),
            const SectionTitle('3. Letters and numbers',
                subtitle: 'Text mode: each letter is its alphabet position in '
                    '5 bits (long = 1, short = 0). Digits start with long-short.'),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final c in [
                        ...List.generate(
                            26, (i) => String.fromCharCode(65 + i)),
                        ...List.generate(10, (i) => '$i'),
                      ])
                        SizedBox(
                          width: 40,
                          height: 40,
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(40, 40),
                            ),
                            onPressed: () => playCharacter(c),
                            child: Text(c),
                          ),
                        ),
                    ],
                  ),
                  if (letterInfo != null) ...[
                    const SizedBox(height: 10),
                    Text(letterInfo!,
                        style: const TextStyle(
                            color: purpleLight, fontWeight: FontWeight.bold)),
                  ],
                ],
              ),
            ),
            const SectionTitle('4. Knowledge quiz'),
            Text('Question ${question + 1} of ${questions.length}',
                style: const TextStyle(color: mutedText)),
            const SizedBox(height: 8),
            Text(
              q.question,
              style: const TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 6),
            ...List.generate(q.options.length, (i) {
              Color color = surface;
              IconData? icon;

              if (answered && i == q.correct) {
                color = successColor.withValues(alpha: .22);
                icon = Icons.check_circle;
              }

              if (answered && i == selected && i != q.correct) {
                color = errorColor.withValues(alpha: .2);
                icon = Icons.cancel;
              }

              return Card(
                color: color,
                child: ListTile(
                  title: Text(q.options[i]),
                  trailing: icon == null ? null : Icon(icon),
                  onTap: () => choose(i),
                ),
              );
            }),
            if (answered) ...[
              InfoBanner(
                icon:
                    selected == q.correct ? Icons.celebration : Icons.lightbulb,
                color: selected == q.correct ? successColor : warningColor,
                text: '${selected == q.correct ? 'Correct! ' : 'Not quite. '}'
                    '${q.why}',
              ),
              Text('Score: $score / ${question + 1}'),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: next,
                child: Text(question == questions.length - 1
                    ? 'Finish and restart'
                    : 'Next'),
              ),
            ],
            const SizedBox(height: 12),
            const InfoBanner(
              icon: Icons.touch_app,
              text: 'Ready to test your sense of touch? Lab → Recognise plays '
                  'patterns without showing them and measures your accuracy.',
            ),
          ],
        );
      },
    );
  }
}
