import 'package:flutter/material.dart';

import '../../haptics/haptic_lang.dart';
import '../../haptics/haptic_models.dart';
import '../../haptics/haptic_profile.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/haptic_visuals.dart';

/// User personalisation. Every change is saved immediately and used by every
/// pattern the app plays.
class ProfileSection extends StatelessWidget {
  const ProfileSection({super.key});

  static const sample = SemanticMessage(
    event: HapticEvent.navigation,
    urgency: Urgency.medium,
    direction: HapticDirection.left,
    distance: DistanceBand.medium,
    confirm: true,
  );

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final p = app.profile;
        void update(HapticProfile value) =>
            app.updateProfile(value.copyWith(preset: 'Custom'));

        return ListView(
          padding: const EdgeInsets.all(18),
          children: [
            const Heading('My Haptic Profile',
                'Saved on this phone and restored when the app restarts.'),
            LabeledField(
              'Preset',
              ChoiceWrap<String>(
                values: [...HapticProfile.presetNames, 'Custom'],
                selected: p.preset,
                label: (v) => v,
                onSelected: (v) {
                  if (v != 'Custom') app.applyPreset(v);
                },
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Vibration strength: ${(p.strength * 100).round()}%'),
                  Text(
                    app.capabilities.hasAmplitudeControl
                        ? 'Sent to the motor as amplitude.'
                        : 'This phone has no amplitude control: strength is '
                            'emulated with pulse length.',
                    style: const TextStyle(color: mutedText, fontSize: 12),
                  ),
                  Slider(
                    value: p.strength,
                    min: 0.2,
                    max: 1.0,
                    divisions: 16,
                    label: '${(p.strength * 100).round()}%',
                    onChanged: (v) => update(p.copyWith(strength: v)),
                  ),
                  Text('Vibration speed: ${p.speedLabel} '
                      '(×${p.speed.toStringAsFixed(2)})'),
                  const Text('Faster = shorter pulses and pauses.',
                      style: TextStyle(color: mutedText, fontSize: 12)),
                  Slider(
                    value: p.speed,
                    min: 0.6,
                    max: 1.6,
                    divisions: 10,
                    label: '×${p.speed.toStringAsFixed(1)}',
                    onChanged: (v) => update(p.copyWith(speed: v)),
                  ),
                  Text('Extra repetitions: ${p.extraRepeats}'),
                  Slider(
                    value: p.extraRepeats.toDouble(),
                    min: 0,
                    max: 3,
                    divisions: 3,
                    label: '+${p.extraRepeats}',
                    onChanged: (v) =>
                        update(p.copyWith(extraRepeats: v.round())),
                  ),
                  const SizedBox(height: 4),
                  const Text('Preferred haptic style'),
                  const SizedBox(height: 6),
                  ChoiceWrap<HapticStyle>(
                    values: HapticStyle.values,
                    selected: p.style,
                    label: (s) => s.label,
                    onSelected: (s) => update(p.copyWith(style: s)),
                  ),
                  const SizedBox(height: 4),
                  Text(p.style.description,
                      style: const TextStyle(color: mutedText, fontSize: 12)),
                ],
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Learning assist'),
                    subtitle:
                        const Text('Adapts speed to your recognition accuracy'),
                    value: p.learningAssist,
                    onChanged: (v) =>
                        app.updateProfile(p.copyWith(learningAssist: v)),
                  ),
                  Text(app.learningExplanation,
                      style: const TextStyle(color: mutedText, fontSize: 13)),
                ],
              ),
            ),
            const SectionTitle('Test my profile',
                subtitle: 'Navigation • left • medium distance • confirmed'),
            AppCard(
              child: Column(
                children: [
                  PatternTimeline(app.renderMessage(sample)),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () async {
                        final outcome = await app.playMessage(
                            sample, 'Profile test (${p.preset})');
                        if (context.mounted) showPlayOutcome(context, outcome);
                      },
                      icon: const Icon(Icons.vibration),
                      label: const Text('Play with my profile'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
