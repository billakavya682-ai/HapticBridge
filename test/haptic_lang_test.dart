import 'package:flutter_test/flutter_test.dart';
import 'package:haptic_bridge/data/stats.dart';
import 'package:haptic_bridge/haptics/haptic_engine.dart';
import 'package:haptic_bridge/haptics/haptic_lang.dart';
import 'package:haptic_bridge/haptics/haptic_models.dart';
import 'package:haptic_bridge/haptics/haptic_profile.dart';
import 'package:haptic_bridge/haptics/pattern_library.dart';

const ampPhone = DeviceCapabilities(
    checked: true, hasVibrator: true, hasAmplitudeControl: true);
const basicPhone = DeviceCapabilities(
    checked: true, hasVibrator: true, hasAmplitudeControl: false);

/// Every valid semantic message.
List<SemanticMessage> allMessages() {
  final out = <SemanticMessage>[];
  for (final event in HapticEvent.values) {
    for (final urgency in Urgency.values) {
      for (final confirm in [false, true]) {
        if (event != HapticEvent.navigation) {
          out.add(SemanticMessage(event: event, urgency: urgency, confirm: confirm));
          continue;
        }
        for (final direction in HapticDirection.values) {
          final distances = direction == HapticDirection.arrived
              ? <DistanceBand?>[null]
              : DistanceBand.values;
          for (final distance in distances) {
            out.add(SemanticMessage(
              event: event,
              urgency: urgency,
              direction: direction,
              distance: distance,
              confirm: confirm,
            ));
          }
        }
      }
    }
  }
  return out;
}

/// Profiles spanning the extremes of every personalisation setting.
List<HapticProfile> profiles() {
  final out = <HapticProfile>[
    for (final name in HapticProfile.presetNames) HapticProfile.preset(name),
  ];
  for (final style in HapticStyle.values) {
    for (final speed in [0.6, 1.6]) {
      for (final strength in [0.2, 1.0]) {
        out.add(HapticProfile.preset('Normal').copyWith(
          preset: 'Custom',
          style: style,
          speed: speed,
          strength: strength,
          extraRepeats: 3,
        ));
      }
    }
  }
  return out;
}

void main() {
  group('Text mode (original HapticLang format)', () {
    test('encodes letters as 5-bit codes, digits as D, spaces as /', () {
      expect(HapticLang.encode('Hi 5'), '01000 01001 / D5');
    });

    test('round-trips letters, digits and symbols', () {
      for (final text in ['HELLO WORLD', 'SOS 112', 'HI, YOU!', 'A-Z?']) {
        expect(HapticLang.decode(HapticLang.encode(text)), text);
      }
    });

    test('decoder accepts lowercase hex (old encoder output)', () {
      expect(HapticLang.decode('X2c'), ',');
    });

    test('rejects invalid tokens', () {
      expect(() => HapticLang.decode('11111'), throwsFormatException);
      expect(() => HapticLang.decode('HELLO'), throwsFormatException);
    });

    test('vibration timings decode back to the same text on any phone', () {
      for (final text in ['HELLO', 'GO 2 GATE 7', 'OK!']) {
        final code = HapticLang.encode(text);
        final expected = text.replaceAll('!', '?');
        for (final caps in [ampPhone, basicPhone]) {
          for (final profile in profiles()) {
            for (final env in EnvironmentMode.values) {
              final rendered = AdaptiveHapticEngine.render(
                HapticLang.textPattern(code),
                AdaptationContext(
                    profile: profile, environment: env, capabilities: caps),
                maxDurationMs: 600000,
              );
              final result = HapticLang.decodeTextPattern(rendered.timings);
              expect(result.text, expected,
                  reason: '$text ${profile.summary} ${env.name} '
                      'amp=${caps.hasAmplitudeControl}: ${result.error}');
              expect(result.consistent, isTrue);
            }
          }
        }
      }
    });

    test('digits play differently from zero bits (old bug)', () {
      expect(HapticLang.textTokenSymbols('D5'), '-..-.-');
      expect(HapticLang.textTokenSymbols('D0'), '-.....');
    });

    test('legacy pattern() still returns an Android waveform', () {
      final timings = HapticLang.pattern(HapticLang.encode('HI'));
      expect(timings.first, 0);
      expect(timings.length.isEven, isTrue);
    });
  });

  group('Semantic mode', () {
    test('code example from the challenge', () {
      const message = SemanticMessage(
        event: HapticEvent.navigation,
        urgency: Urgency.high,
        direction: HapticDirection.left,
        distance: DistanceBand.near,
        confirm: true,
      );
      expect(message.toCode(), 'HL1|NAV|DIR:L|URG:H|DST:N|CNF:1');
      expect(HapticLang.decodeSemantic(message.toCode()), message);
    });

    test('every message round-trips through its code', () {
      for (final message in allMessages()) {
        expect(HapticLang.decodeSemantic(message.toCode()), message);
      }
    });

    test('bad codes are rejected with a clear error', () {
      expect(() => HapticLang.decodeSemantic('HELLO'), throwsFormatException);
      expect(() => HapticLang.decodeSemantic('HL1|NAV|URG:H'),
          throwsFormatException);
      expect(() => HapticLang.decodeSemantic('HL1|NTF|URG:Z'),
          throwsFormatException);
    });

    test('every message decodes from its vibration after any adaptation', () {
      var checked = 0;
      for (final message in allMessages()) {
        for (final caps in [ampPhone, basicPhone]) {
          for (final profile in profiles()) {
            for (final env in EnvironmentMode.values) {
              for (final learning in [0.9, 1.0, 1.25]) {
                final rendered = AdaptiveHapticEngine.render(
                  HapticLang.semanticPattern(message),
                  AdaptationContext(
                    profile: profile,
                    environment: env,
                    capabilities: caps,
                    urgency: message.urgency,
                    learningFactor: learning,
                  ),
                );
                final result =
                    HapticLang.decodeSemanticPattern(rendered.timings);
                expect(result.message, message,
                    reason: '${message.toCode()} ${profile.summary} '
                        '${env.name} amp=${caps.hasAmplitudeControl} '
                        'learn=$learning: ${result.error} ${result.symbols}');
                expect(result.frames, rendered.frames);
                expect(result.consistent, isTrue);
                checked++;
              }
            }
          }
        }
      }
      expect(checked, greaterThan(10000));
    });
  });

  group('Adaptive engine', () {
    final message = HapticLang.semanticPattern(const SemanticMessage(
      event: HapticEvent.navigation,
      urgency: Urgency.medium,
      direction: HapticDirection.right,
      distance: DistanceBand.medium,
    ));

    RenderedHaptic render({
      EnvironmentMode env = EnvironmentMode.normal,
      Urgency urgency = Urgency.medium,
      DeviceCapabilities caps = ampPhone,
      HapticProfile? profile,
    }) =>
        AdaptiveHapticEngine.render(
          message,
          AdaptationContext(
            profile: profile ?? HapticProfile.preset('Normal'),
            environment: env,
            capabilities: caps,
            urgency: urgency,
          ),
        );

    test('noisy environment: longer, stronger, more repetitions', () {
      final quiet = render(env: EnvironmentMode.quiet);
      final noisy = render(env: EnvironmentMode.noisy);
      expect(noisy.unitMs, greaterThan(quiet.unitMs));
      expect(noisy.intensity, greaterThan(quiet.intensity));
      expect(noisy.frames, greaterThan(quiet.frames));
    });

    test('urgency raises intensity and repetitions', () {
      final low = render(urgency: Urgency.low);
      final emergency = render(urgency: Urgency.emergency);
      expect(emergency.intensity, greaterThan(low.intensity));
      expect(emergency.frames, 3);
      expect(low.frames, 1);
    });

    test('amplitudes only used when the hardware supports them', () {
      expect(render(caps: ampPhone).usesAmplitude, isTrue);
      expect(render(caps: basicPhone).usesAmplitude, isFalse);
      final basic = render(caps: basicPhone);
      for (var i = 1; i < basic.timings.length; i += 2) {
        expect(basic.timings[i], greaterThanOrEqualTo(60));
      }
    });

    test('waveform is valid for Android createWaveform', () {
      final r = render(env: EnvironmentMode.noisy, urgency: Urgency.emergency);
      expect(r.timings.length, r.amplitudes.length);
      expect(r.timings.length.isEven, isTrue);
      for (var i = 0; i < r.amplitudes.length; i++) {
        if (i.isEven) {
          expect(r.amplitudes[i], 0);
        } else {
          expect(r.amplitudes[i], inInclusiveRange(1, 255));
        }
      }
      expect(r.totalMs, lessThanOrEqualTo(AdaptiveHapticEngine.maxTotalMs));
    });

    test('speed preference changes timing', () {
      final slow = render(
          profile: HapticProfile.preset('Normal').copyWith(speed: 0.6));
      final fast = render(
          profile: HapticProfile.preset('Normal').copyWith(speed: 1.6));
      expect(slow.totalMs, greaterThan(fast.totalMs));
    });

    test('library patterns are all distinct', () {
      final symbols = HapticPatterns.all.map((p) => p.symbols).toSet();
      expect(symbols.length, HapticPatterns.all.length);
    });
  });

  group('Recognition accuracy', () {
    test('accuracy = correct / attempts × 100', () {
      var stats = const RecognitionStats.empty();
      expect(stats.total.accuracy, isNull);
      for (final ok in [true, true, false, true]) {
        stats = stats.record(RecognitionEntry(
          time: DateTime(2026),
          category: 'direction',
          item: 'left',
          answer: ok ? 'left' : 'right',
          correct: ok,
          responseMs: 1000,
        ));
      }
      expect(stats.total.attempts, 4);
      expect(stats.total.correct, 3);
      expect(stats.total.accuracy, 75);
      expect(stats.categories['direction']!.accuracy, 75);
      expect(stats.averageResponseMs, 1000);
    });

    test('stats survive JSON round trip', () {
      final stats = const RecognitionStats.empty().record(RecognitionEntry(
        time: DateTime(2026),
        category: 'pattern',
        item: 'warning',
        answer: 'warning',
        correct: true,
        responseMs: 800,
      ));
      final copy = RecognitionStats.fromJson(stats.toJson());
      expect(copy.total.attempts, 1);
      expect(copy.items['pattern:warning']!.correct, 1);
      expect(copy.log.single.responseMs, 800);
    });
  });
}
