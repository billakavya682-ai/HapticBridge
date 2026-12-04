import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:vibration/vibration.dart';

import 'haptic_models.dart';
import 'haptic_profile.dart';

/// Native Android channel implemented in MainActivity.kt.
const hapticsChannel = MethodChannel('com.example.haptic_bridge/haptics');

/// Everything that influences how a pattern is rendered.
class AdaptationContext {
  const AdaptationContext({
    required this.profile,
    required this.environment,
    required this.capabilities,
    this.urgency,
    this.learningFactor = 1.0,
    this.repeatOverride,
    this.strengthOverride,
  });

  final HapticProfile profile;
  final EnvironmentMode environment;
  final DeviceCapabilities capabilities;

  /// Null for plain library patterns played without an urgency context.
  final Urgency? urgency;

  /// From the user's learning profile. > 1 slows patterns down.
  final double learningFactor;

  /// Exact repetition count chosen by the user for one playback.
  final int? repeatOverride;

  /// Strength chosen by the user for one playback.
  final double? strengthOverride;
}

/// Converts unit-based patterns into device-ready waveforms.
///
/// The same [HapticPattern] produces different timings and amplitudes for
/// different users, environments, urgency levels and phones. Meaning is kept
/// in the *relative* timing (short vs long pulses, gaps, tempo), so the output
/// can still be decoded by [HapticLang.decodeSemanticPattern] after adaptation.
class AdaptiveHapticEngine {
  static const double baseUnitMs = 110;
  static const double minUnitMs = 50;
  static const double maxUnitMs = 280;
  static const int maxTotalMs = 20000;
  static const int maxFrames = 5;

  static RenderedHaptic render(
    HapticPattern pattern,
    AdaptationContext context, {
    int maxDurationMs = maxTotalMs,
  }) {
    final notes = <String>[];
    final profile = context.profile;
    final env = context.environment;
    final urgency = context.urgency;
    final caps = context.capabilities;

    // 1. Timing unit.
    final urgencyDuration = urgency?.durationFactor ?? 1.0;
    var unit = baseUnitMs *
        env.durationFactor *
        urgencyDuration *
        context.learningFactor /
        profile.speed;
    unit = unit.clamp(minUnitMs, maxUnitMs);
    final dash = unit * profile.style.dashRatio;

    notes.add(
      'Base unit ${baseUnitMs.round()} ms → ${unit.round()} ms '
      '(speed ×${profile.speed.toStringAsFixed(2)}, '
      '${env.label.toLowerCase()} environment ×${env.durationFactor}'
      '${urgency != null ? ', ${urgency.label.toLowerCase()} urgency ×${urgency.durationFactor}' : ''}'
      '${context.learningFactor != 1.0 ? ', learning assist ×${context.learningFactor.toStringAsFixed(2)}' : ''}).',
    );
    notes.add(
      '${profile.style.label} style: long pulse = '
      '${profile.style.dashRatio} × short (${dash.round()} ms).',
    );

    // 2. Intensity.
    final strength = context.strengthOverride ?? profile.strength;
    final intensity = (strength *
            env.intensityFactor *
            (urgency?.intensityFactor ?? 0.8) *
            profile.style.intensityFactor)
        .clamp(0.05, 1.0)
        .toDouble();
    final usesAmplitude = caps.hasAmplitudeControl;
    if (usesAmplitude) {
      notes.add(
        'Intensity ${(intensity * 100).round()}% '
        '(amplitude ${math.max(1, (255 * intensity).round())}/255) '
        'applied by the vibration motor.',
      );
    } else if (caps.checked && caps.hasVibrator) {
      notes.add(
        'This phone has no amplitude control, so intensity '
        '${(intensity * 100).round()}% is emulated by making pulses '
        '${intensity >= 0.43 ? 'longer' : 'shorter'}, and pulses are at '
        'least ${caps.minPulseMs} ms.',
      );
    }

    // 3. Repetition.
    var frames = context.repeatOverride ??
        ((urgency?.repeats ?? 1) + profile.extraRepeats + env.extraRepeats);
    frames = frames.clamp(1, maxFrames);
    if (context.repeatOverride == null) {
      notes.add(
        'Plays $frames× (${urgency?.label ?? 'standard'} urgency '
        '${urgency?.repeats ?? 1}×'
        '${profile.extraRepeats > 0 ? ' + ${profile.extraRepeats} personal' : ''}'
        '${env.extraRepeats > 0 ? ' + ${env.extraRepeats} noisy environment' : ''}).',
      );
    } else {
      notes.add('Plays $frames× (chosen for this playback).');
    }

    // 4. Build one frame.
    final minPulse = caps.minPulseMs;
    final frameOn = <int>[];
    final frameGaps = <int>[];
    final frameAmps = <int>[];
    for (var i = 0; i < pattern.pulses.length; i++) {
      final pulse = pattern.pulses[i];
      double onMs;
      switch (pulse.kind) {
        case PulseKind.dot:
          onMs = unit;
          break;
        case PulseKind.dash:
          onMs = dash;
          break;
        case PulseKind.custom:
          onMs = unit * pulse.units;
          break;
      }
      final level = (intensity * pulse.level).clamp(0.02, 1.0);
      if (!usesAmplitude) {
        // Intensity emulation: stronger settings feel stronger by lasting longer.
        onMs *= 0.85 + 0.35 * level;
      }
      frameOn.add(math.max(minPulse, onMs.round()));
      frameAmps.add(math.max(1, (255 * level).round()));
      frameGaps.add(math.max(20, (pulse.gapAfter * unit).round()));
    }
    final frameGapMs = math.max(200, (pattern.frameGap * unit).round());

    int frameLength() {
      var total = 0;
      for (var i = 0; i < frameOn.length; i++) {
        total += frameOn[i];
        if (i < frameOn.length - 1) total += frameGaps[i];
      }
      return total;
    }

    final singleFrame = frameLength();
    while (frames > 1 &&
        singleFrame * frames + frameGapMs * (frames - 1) > maxDurationMs) {
      frames--;
      if (frames == 1) {
        notes.add('Repetitions reduced to keep the signal under '
            '${maxDurationMs ~/ 1000} s.');
      }
    }

    // 5. Assemble the Android waveform [off, on, off, on, ...].
    final timings = <int>[0];
    final amplitudes = <int>[0];
    for (var f = 0; f < frames; f++) {
      for (var i = 0; i < frameOn.length; i++) {
        timings.add(frameOn[i]);
        amplitudes.add(frameAmps[i]);
        final lastPulse = i == frameOn.length - 1;
        if (!lastPulse) {
          timings.add(frameGaps[i]);
          amplitudes.add(0);
        } else if (f < frames - 1) {
          timings.add(frameGapMs);
          amplitudes.add(0);
        }
      }
    }

    return RenderedHaptic(
      pattern: pattern,
      timings: timings,
      amplitudes: amplitudes,
      frames: frames,
      unitMs: unit,
      dashMs: dash,
      intensity: intensity,
      usesAmplitude: usesAmplitude,
      notes: notes,
    );
  }
}

/// Low-level access to the vibration motor (kept from the original app and
/// extended with capability detection and amplitude-aware playback).
class HapticEngine {
  static Future<bool> available() async {
    try {
      return await Vibration.hasVibrator();
    } catch (_) {
      return false;
    }
  }

  /// Original API: plays a raw [off, on, off, on...] pattern, scaling pulse
  /// length by [strength]. Still used for quick one-off signals.
  static Future<void> play(
    List<int> pattern, {
    double strength = 1,
  }) async {
    if (!await available()) return;

    var index = 0;
    final adjusted = pattern.map((v) {
      final isPulse = index.isOdd;
      index++;
      if (v == 0 || !isPulse) return v;
      return (v * strength).round().clamp(1, 1500);
    }).toList();

    await Vibration.vibrate(pattern: adjusted);
  }

  /// Plays an adapted waveform. Amplitudes are only sent when the hardware
  /// supports them (the plugin would ignore them otherwise anyway).
  static Future<void> playRendered(RenderedHaptic rendered) async {
    if (rendered.timings.length < 2) return;
    if (rendered.usesAmplitude) {
      await Vibration.vibrate(
        pattern: rendered.timings,
        intensities: rendered.amplitudes,
      );
    } else {
      await Vibration.vibrate(pattern: rendered.timings);
    }
  }

  static Future<void> stop() async {
    try {
      await Vibration.cancel();
    } catch (e) {
      debugPrint('Vibration cancel failed: $e');
    }
  }

  /// Detects vibration hardware features. Never throws.
  static Future<DeviceCapabilities> detectCapabilities() async {
    var hasVibrator = false;
    var amplitude = false;
    String? error;
    try {
      hasVibrator =
          await Vibration.hasVibrator().timeout(const Duration(seconds: 3));
      if (hasVibrator) {
        amplitude = await Vibration.hasAmplitudeControl()
            .timeout(const Duration(seconds: 3));
      }
    } catch (e) {
      error = 'Vibration plugin unavailable: $e';
    }

    Map<Object?, Object?>? native;
    try {
      native = await hapticsChannel
          .invokeMapMethod<Object?, Object?>('getCapabilities')
          .timeout(const Duration(seconds: 3));
    } catch (e) {
      // Not running on Android with the native code (e.g. tests or iOS).
      native = null;
    }

    final primitives = <String, bool>{};
    final rawPrimitives = native?['primitives'];
    if (rawPrimitives is Map) {
      rawPrimitives.forEach((key, value) {
        if (value is bool) primitives[key.toString()] = value;
      });
    }

    return DeviceCapabilities(
      checked: true,
      hasVibrator: hasVibrator || native?['hasVibrator'] == true,
      hasAmplitudeControl: amplitude || native?['hasAmplitudeControl'] == true,
      hasFrequencyControl: native?['hasFrequencyControl'] as bool?,
      sdkInt: (native?['sdkInt'] as num?)?.toInt(),
      manufacturer: native?['manufacturer']?.toString(),
      model: native?['model']?.toString(),
      vibratorCount: (native?['vibratorCount'] as num?)?.toInt(),
      primitives: primitives,
      nativeProbe: native != null,
      error: error,
    );
  }
}
