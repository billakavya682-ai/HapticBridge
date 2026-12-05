import 'package:flutter/material.dart';

import '../../haptics/haptic_models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/haptic_visuals.dart';

/// Shows what the vibration hardware can actually do and how the engine
/// adapts to it.
class DeviceSection extends StatelessWidget {
  const DeviceSection({super.key});

  /// Five pulses with rising intensity. Only distinguishable on phones with
  /// amplitude control; on others they are rendered with rising length.
  static const intensitySweep = HapticPattern(
    id: 'sweep',
    name: 'Intensity sweep',
    meaning: 'Five pulses from weak to strong',
    symbols: '-----',
    pulses: [
      Pulse.custom(3, gapAfter: 2, level: 0.2),
      Pulse.custom(3, gapAfter: 2, level: 0.4),
      Pulse.custom(3, gapAfter: 2, level: 0.6),
      Pulse.custom(3, gapAfter: 2, level: 0.8),
      Pulse.custom(3, gapAfter: 2, level: 1.0),
    ],
  );

  /// Pulses getting shorter, to feel the motor's limits.
  static const shortnessTest = HapticPattern(
    id: 'min',
    name: 'Shortest pulse test',
    meaning: 'Pulses getting shorter',
    symbols: '-....',
    pulses: [
      Pulse.custom(1.5, gapAfter: 3),
      Pulse.custom(1.0, gapAfter: 3),
      Pulse.custom(0.6, gapAfter: 3),
      Pulse.custom(0.4, gapAfter: 3),
      Pulse.custom(0.25, gapAfter: 3),
    ],
  );

  Widget row(String label, String value, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 5,
              child: Text(label, style: const TextStyle(color: mutedText)),
            ),
            Expanded(
              flex: 4,
              child: Text(
                value,
                textAlign: TextAlign.right,
                style: TextStyle(fontWeight: FontWeight.bold, color: color),
              ),
            ),
          ],
        ),
      );

  String yesNo(bool? value) =>
      value == null ? 'Not reported' : (value ? 'Yes' : 'No');

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final caps = app.capabilities;
        final supportedPrimitives =
            caps.primitives.entries.where((e) => e.value).map((e) => e.key);
        return ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Heading('Device Capabilities', caps.deviceName),
            AppCard(
              child: Column(
                children: [
                  row('Vibration motor', yesNo(caps.hasVibrator),
                      color: caps.hasVibrator ? successColor : warningColor),
                  row('Intensity (amplitude) control',
                      yesNo(caps.hasAmplitudeControl)),
                  row('Hardware frequency control',
                      yesNo(caps.hasFrequencyControl)),
                  row('Android API level', caps.sdkInt?.toString() ?? '–'),
                  row('Vibrator count', caps.vibratorCount?.toString() ?? '–'),
                  row(
                      'Haptic primitives',
                      caps.sdkInt != null && caps.sdkInt! < 30
                          ? 'Needs Android 11+'
                          : supportedPrimitives.isEmpty
                              ? 'None reported'
                              : supportedPrimitives.join(', ')),
                  row('Shortest pulse used', '${caps.minPulseMs} ms'),
                  row('Native probe', caps.nativeProbe ? 'OK' : 'Unavailable'),
                ],
              ),
            ),
            if (caps.error != null)
              InfoBanner(
                  icon: Icons.error_outline,
                  color: errorColor,
                  text: caps.error!),
            const SectionTitle('How HapticBridge adapts to this phone'),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _point(
                    caps.hasVibrator,
                    caps.hasVibrator
                        ? 'Patterns are played on the vibration motor.'
                        : 'No motor: patterns are shown visually (flashing '
                            'icon and timelines) so the app stays usable.',
                  ),
                  _point(
                    caps.hasAmplitudeControl,
                    caps.hasAmplitudeControl
                        ? 'Strength, urgency and environment change the '
                            'amplitude of each pulse (1–255).'
                        : 'No amplitude control: intensity is emulated with '
                            'pulse length, and pulses are at least 60 ms so '
                            'basic motors can spin up.',
                  ),
                  _point(
                    false,
                    'Frequency (motor pitch) is not controllable through the '
                    'vibration plugin on any phone. HapticLang uses rhythm '
                    'frequency instead: pulse count, length and tempo, which '
                    'every phone can play.',
                  ),
                  _point(
                    true,
                    'Meaning is carried by relative timing, so the same '
                    'message stays decodable on every phone.',
                  ),
                ],
              ),
            ),
            const SectionTitle('Hardware tests'),
            _test(
                context,
                intensitySweep,
                caps.hasAmplitudeControl
                    ? 'You should feel the pulses get stronger.'
                    : 'Your phone cannot change strength, so pulses get '
                        'slightly longer instead.'),
            _test(
                context,
                shortnessTest,
                'If the last pulses disappear, your motor needs longer pulses '
                '– choose a slower speed in your profile.'),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: app.refreshCapabilities,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Re-check'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: app.stop,
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop'),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _point(bool ok, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(ok ? Icons.check_circle : Icons.info_outline,
                size: 18, color: ok ? successColor : purpleLight),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
          ],
        ),
      );

  Widget _test(BuildContext context, HapticPattern pattern, String hint) {
    final app = AppState.instance;
    final rendered = app.render(pattern, repeats: 1);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(pattern.name,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
              IconButton(
                icon: const Icon(Icons.vibration, color: purple),
                onPressed: () async {
                  final outcome = await app.playRendered(
                      rendered, 'Device test: ${pattern.name}');
                  if (context.mounted) showPlayOutcome(context, outcome);
                },
              ),
            ],
          ),
          Text(hint, style: const TextStyle(color: mutedText, fontSize: 12)),
          const SizedBox(height: 8),
          PatternTimeline(rendered, height: 40),
        ],
      ),
    );
  }
}
