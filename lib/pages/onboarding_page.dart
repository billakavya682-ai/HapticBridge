import 'package:flutter/material.dart';

import '../haptics/haptic_lang.dart';
import '../haptics/haptic_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Three-slide introduction shown on first launch (and from Home on request).
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, this.replay = false});

  /// True when opened again from Home: finishing just closes the screen.
  final bool replay;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final controller = PageController();
  int page = 0;

  static const example = SemanticMessage(
    event: HapticEvent.navigation,
    urgency: Urgency.high,
    direction: HapticDirection.left,
    distance: DistanceBand.near,
    confirm: true,
  );

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> finish() async {
    if (widget.replay) {
      Navigator.of(context).pop();
    } else {
      await AppState.instance.completeOnboarding();
    }
  }

  void next() {
    if (page == 2) {
      finish();
    } else {
      controller.nextPage(
          duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    }
  }

  Future<void> feelExample() async {
    final outcome = await AppState.instance
        .playMessage(example, 'Introduction example', log: false);
    if (mounted) showPlayOutcome(context, outcome);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: finish,
                child: Text(widget.replay ? 'Close' : 'Skip'),
              ),
            ),
            Expanded(
              child: PageView(
                controller: controller,
                onPageChanged: (v) => setState(() => page = v),
                children: [
                  _slide(
                    icon: Icons.vibration,
                    title: 'Feel the message',
                    body: 'Phones talk with text, pictures and sound. '
                        'HapticBridge adds touch: structured information you '
                        'can understand without looking at the screen.',
                    child: const _ExampleCard(
                      before: 'Notification: "Navigation alert"',
                      after: 'Direction + urgency + distance + confirmation, '
                          'felt as one vibration sequence',
                    ),
                  ),
                  _slide(
                    icon: Icons.translate,
                    title: 'A language made of pulses',
                    body: 'HapticLang builds every message from short (•) and '
                        'long (▬) pulses, always in the same order.',
                    child: AppCard(
                      child: Column(
                        children: [
                          for (final f in HapticLang.fields(example))
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 82,
                                    child: Text(f.name,
                                        style:
                                            const TextStyle(color: mutedText)),
                                  ),
                                  SymbolText(f.symbols, size: 13),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(f.value,
                                        overflow: TextOverflow.ellipsis),
                                  ),
                                ],
                              ),
                            ),
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: feelExample,
                              icon: const Icon(Icons.touch_app),
                              label: const Text('Feel this example'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  _slide(
                    icon: Icons.insights,
                    title: 'Personal and measurable',
                    body: 'The same message adapts to you, your surroundings '
                        'and your phone. Practise, test yourself and watch '
                        'your recognition accuracy grow.',
                    child: const AppCard(
                      child: Column(
                        children: [
                          _Point(Icons.tune,
                              'Strength, speed and style that suit you'),
                          _Point(Icons.volume_up,
                              'Quiet, normal and noisy environments'),
                          _Point(Icons.memory,
                              'Adapts to what your vibration motor can do'),
                          _Point(Icons.track_changes,
                              'Accuracy = correct ÷ attempts × 100'),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
              child: Row(
                children: [
                  for (var i = 0; i < 3; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      margin: const EdgeInsets.only(right: 6),
                      width: i == page ? 22 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: i == page ? purple : Colors.white24,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  const Spacer(),
                  FilledButton(
                    onPressed: next,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Text(page == 2
                          ? (widget.replay ? 'Done' : 'Get started')
                          : 'Next'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _slide({
    required IconData icon,
    required String title,
    required String body,
    required Widget child,
  }) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      children: [
        Container(
          width: 72,
          height: 72,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              colors: [Color(0xFF6D28D9), Color(0xFF251744)],
            ),
            boxShadow: [
              BoxShadow(color: purple.withValues(alpha: 0.4), blurRadius: 24),
            ],
          ),
          child: Icon(icon, size: 34, color: Colors.white),
        ),
        const SizedBox(height: 22),
        Text(title,
            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        Text(body,
            style:
                const TextStyle(color: mutedText, fontSize: 16, height: 1.4)),
        const SizedBox(height: 20),
        child,
      ],
    );
  }
}

class _ExampleCard extends StatelessWidget {
  const _ExampleCard({required this.before, required this.after});

  final String before;
  final String after;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AppCard(
          child: Row(
            children: [
              const Icon(Icons.notifications_none, color: mutedText),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('INSTEAD OF',
                        style: TextStyle(
                            color: mutedText, fontSize: 11, letterSpacing: 1)),
                    const SizedBox(height: 4),
                    Text(before),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Icon(Icons.arrow_downward, color: purple),
        AppCard(
          borderColor: purple,
          child: Row(
            children: [
              const Icon(Icons.vibration, color: purple),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('THE PHONE COMMUNICATES',
                        style: TextStyle(
                            color: purpleLight,
                            fontSize: 11,
                            letterSpacing: 1)),
                    const SizedBox(height: 4),
                    Text(after),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, color: purple, size: 20),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
