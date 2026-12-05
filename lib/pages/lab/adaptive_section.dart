import 'package:flutter/material.dart';

import '../../haptics/haptic_lang.dart';
import '../../haptics/haptic_models.dart';
import '../../haptics/pattern_library.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/haptic_visuals.dart';

/// Adaptive signal generation: one message, many suitable renderings.
class AdaptiveSection extends StatefulWidget {
  const AdaptiveSection({super.key});

  @override
  State<AdaptiveSection> createState() => _AdaptiveSectionState();
}

class _AdaptiveSectionState extends State<AdaptiveSection>
    with AutomaticKeepAliveClientMixin {
  final app = AppState.instance;

  /// 'semantic' or a library pattern id.
  String source = 'semantic';
  Urgency urgency = Urgency.medium;

  static const navMessage = SemanticMessage(
    event: HapticEvent.navigation,
    urgency: Urgency.medium,
    direction: HapticDirection.right,
    distance: DistanceBand.near,
    confirm: false,
  );

  @override
  bool get wantKeepAlive => true;

  HapticPattern get pattern {
    if (source == 'semantic') {
      return HapticLang.semanticPattern(SemanticMessage(
        event: navMessage.event,
        urgency: urgency,
        direction: navMessage.direction,
        distance: navMessage.distance,
      ));
    }
    return HapticPatterns.byId(source) ?? HapticPatterns.shortPulse;
  }

  Future<void> play(EnvironmentMode env) async {
    final rendered = app.render(pattern, urgency: urgency, environment: env);
    final outcome = await app.playRendered(rendered,
        'Adaptive: ${pattern.name} • ${urgency.label} • ${env.label}');
    if (mounted) showPlayOutcome(context, outcome);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final p = pattern;
        return ListView(
          padding: const EdgeInsets.all(18),
          children: [
            const Heading('Adaptive Signal Generator',
                'The same meaning is rendered differently for each situation.'),
            LabeledField(
              'Signal',
              ChoiceWrap<String>(
                values: [
                  'semantic',
                  'warning',
                  'emergency',
                  'success',
                  'double'
                ],
                selected: source,
                label: (id) => id == 'semantic'
                    ? 'Navigation: right, near'
                    : HapticPatterns.byId(id)!.name,
                onSelected: (id) => setState(() => source = id),
              ),
            ),
            LabeledField(
              'Urgency',
              ChoiceWrap<Urgency>(
                values: Urgency.values,
                selected: urgency,
                label: (u) => u.label,
                onSelected: (u) => setState(() => urgency = u),
              ),
            ),
            LabeledField(
              'My current environment (saved, used everywhere)',
              ChoiceWrap<EnvironmentMode>(
                values: EnvironmentMode.values,
                selected: app.environment,
                label: (e) => e.label,
                icon: (e) => switch (e) {
                  EnvironmentMode.quiet => Icons.volume_off,
                  EnvironmentMode.normal => Icons.volume_down,
                  EnvironmentMode.noisy => Icons.volume_up,
                },
                onSelected: app.setEnvironment,
              ),
            ),
            Text('${app.environment.example}. ${app.environment.explanation}',
                style: const TextStyle(color: mutedText, fontSize: 13)),
            const SectionTitle('Compare: one signal, three environments'),
            for (final env in EnvironmentMode.values) _envCard(p, env),
            const SectionTitle('Adaptation rules'),
            AppCard(
              child: Table(
                columnWidths: const {0: FlexColumnWidth(1.3)},
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: [
                  _row(['', 'Length', 'Intensity', 'Repeats'], header: true),
                  for (final e in EnvironmentMode.values)
                    _row([
                      e.label,
                      '×${e.durationFactor}',
                      '×${e.intensityFactor}',
                      e.extraRepeats > 0 ? '+${e.extraRepeats}' : '–',
                    ]),
                  for (final u in Urgency.values)
                    _row([
                      '${u.label} urgency',
                      '×${u.durationFactor}',
                      '×${u.intensityFactor}',
                      '${u.repeats}×',
                    ]),
                ],
              ),
            ),
            const InfoBanner(
              text: 'Personal profile (strength, speed, style, extra repeats) '
                  'and learning assist are applied on top. Meaning stays in the '
                  'relative timing, so every version decodes to the same '
                  'message.',
            ),
          ],
        );
      },
    );
  }

  Widget _envCard(HapticPattern p, EnvironmentMode env) {
    final rendered = app.render(p, urgency: urgency, environment: env);
    final current = env == app.environment;
    return AppCard(
      borderColor: current ? purple : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${env.label}${current ? ' (current)' : ''}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              IconButton(
                tooltip: 'Play ${env.label}',
                icon: const Icon(Icons.vibration, color: purple),
                onPressed: () => play(env),
              ),
            ],
          ),
          PatternTimeline(rendered, height: 44),
        ],
      ),
    );
  }

  TableRow _row(List<String> cells, {bool header = false}) => TableRow(
        children: [
          for (final c in cells)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
              child: Text(
                c,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: header ? FontWeight.bold : FontWeight.normal,
                  color: header ? mutedText : Colors.white,
                ),
              ),
            ),
        ],
      );
}
