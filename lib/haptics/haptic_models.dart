// Core data types shared by HapticLang, the adaptive engine and the UI.
//
// All pattern timing is expressed in abstract "units". The adaptive engine
// converts units to milliseconds for one specific user, environment, urgency
// level and device. This keeps meaning (the HapticLang symbols) separate from
// how it is rendered on a particular phone.

/// The kind of information being sent. Field 1 of every HapticLang frame.
enum HapticEvent {
  navigation('NAV', 'Navigation', '-', 'One long pulse'),
  notification('NTF', 'Notification', '.', 'One short pulse'),
  message('MSG', 'Message', '..', 'Two short pulses'),
  warning('WRN', 'Warning', '-.', 'Long then short'),
  success('SUC', 'Success', '.-', 'Short then long');

  const HapticEvent(this.code, this.label, this.symbols, this.feel);

  final String code;
  final String label;
  final String symbols;
  final String feel;

  static HapticEvent? fromCode(String code) {
    for (final value in values) {
      if (value.code == code.toUpperCase()) return value;
    }
    return null;
  }
}

/// Urgency. Field 2 of every frame, and also an adaptation input:
/// higher urgency gives stronger, snappier pulses and more repetitions.
enum Urgency {
  low('L', 'Low', '.', 1.0, 'One tap', 1.15, 0.55, 1),
  medium('M', 'Medium', '..', 1.0, 'Two taps', 1.0, 0.75, 1),
  high('H', 'High', '...', 1.0, 'Three taps', 0.9, 0.95, 2),
  emergency('E', 'Emergency', '.....', 0.5, 'Rapid burst of five', 0.8, 1.0, 3);

  const Urgency(
    this.code,
    this.label,
    this.symbols,
    this.intraGap,
    this.feel,
    this.durationFactor,
    this.intensityFactor,
    this.repeats,
  );

  final String code;
  final String label;
  final String symbols;

  /// Gap between pulses inside the urgency field, in units.
  final double intraGap;
  final String feel;

  /// Multiplies the base unit length (lower = faster, snappier pulses).
  final double durationFactor;

  /// Multiplies the intensity (amplitude) when the device supports it.
  final double intensityFactor;

  /// How many times the full frame is played.
  final int repeats;

  static Urgency? fromCode(String code) {
    for (final value in values) {
      if (value.code == code.toUpperCase()) return value;
    }
    return null;
  }
}

/// Direction. Field 3, only for navigation frames.
enum HapticDirection {
  left('L', 'Turn left', '..', 'Two short pulses'),
  right('R', 'Turn right', '...', 'Three short pulses'),
  forward('F', 'Go forward', '-', 'One long pulse'),
  uTurn('U', 'U-turn / go back', '---', 'Three long pulses'),
  arrived('A', 'Destination reached', '--', 'Two long pulses');

  const HapticDirection(this.code, this.label, this.symbols, this.feel);

  final String code;
  final String label;
  final String symbols;
  final String feel;

  static HapticDirection? fromCode(String code) {
    for (final value in values) {
      if (value.code == code.toUpperCase()) return value;
    }
    return null;
  }
}

/// Distance. Field 4, only for navigation frames that are not "arrived".
/// Distance is encoded as tempo, like a parking sensor: three short pulses
/// that are slow when far away and rapid when near.
enum DistanceBand {
  far('F', 'Far', 3.0, 'Slow taps', 'more than 300 m'),
  medium('M', 'Medium', 1.5, 'Steady taps', '60 – 300 m'),
  near('N', 'Near', 0.5, 'Rapid taps', 'less than 60 m');

  const DistanceBand(
    this.code,
    this.label,
    this.gapUnits,
    this.feel,
    this.range,
  );

  final String code;
  final String label;

  /// Gap between the three distance pulses, in units.
  final double gapUnits;
  final String feel;
  final String range;

  static const String symbols = '...';

  static DistanceBand? fromCode(String code) {
    for (final value in values) {
      if (value.code == code.toUpperCase()) return value;
    }
    return null;
  }

  /// Classifies a real distance in metres.
  static DistanceBand fromMeters(double meters) {
    if (meters < 60) return DistanceBand.near;
    if (meters <= 300) return DistanceBand.medium;
    return DistanceBand.far;
  }
}

/// User surroundings. Changes duration, intensity and repetition.
enum EnvironmentMode {
  quiet(
    'Quiet',
    'Library, meeting, night',
    0.9,
    0.6,
    0,
    'Shorter, softer pulses so the signal stays discreet.',
  ),
  normal(
    'Normal',
    'Home, office, walking',
    1.0,
    0.85,
    0,
    'Standard pulse length and intensity.',
  ),
  noisy(
    'Noisy',
    'Traffic, bus, crowd, phone in pocket',
    1.3,
    1.0,
    1,
    '30% longer pulses, maximum intensity and one extra repetition so the '
        'signal is not missed.',
  );

  const EnvironmentMode(
    this.label,
    this.example,
    this.durationFactor,
    this.intensityFactor,
    this.extraRepeats,
    this.explanation,
  );

  final String label;
  final String example;
  final double durationFactor;
  final double intensityFactor;
  final int extraRepeats;
  final String explanation;

  static EnvironmentMode fromName(String? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return EnvironmentMode.normal;
  }
}

/// Preferred feel. Changes the contrast between short and long pulses.
enum HapticStyle {
  smooth('Smooth', 2.5, 0.85, 'Softer pulses, gentler long/short contrast'),
  balanced('Balanced', 3.0, 1.0, 'Standard contrast (long = 3 × short)'),
  crisp('Crisp', 3.5, 1.0, 'Very clear long/short contrast for learning');

  const HapticStyle(
    this.label,
    this.dashRatio,
    this.intensityFactor,
    this.description,
  );

  final String label;

  /// Length of a long pulse relative to a short pulse.
  final double dashRatio;
  final double intensityFactor;
  final String description;

  static HapticStyle fromName(String? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return HapticStyle.balanced;
  }
}

enum PulseKind { dot, dash, custom }

/// One vibration pulse followed by a pause. Lengths are in units.
class Pulse {
  const Pulse.dot({this.gapAfter = 1, this.level = 1})
      : kind = PulseKind.dot,
        units = 1;

  const Pulse.dash({this.gapAfter = 1, this.level = 1})
      : kind = PulseKind.dash,
        units = 3;

  const Pulse.custom(this.units, {this.gapAfter = 1, this.level = 1})
      : kind = PulseKind.custom;

  final PulseKind kind;

  /// Only used for [PulseKind.custom]. Dots are 1 unit; dash length comes
  /// from the user's style.
  final double units;

  /// Pause after this pulse, in units.
  final double gapAfter;

  /// Relative intensity 0..1 (only felt on phones with amplitude control).
  final double level;

  Pulse withGap(double gap) {
    switch (kind) {
      case PulseKind.dot:
        return Pulse.dot(gapAfter: gap, level: level);
      case PulseKind.dash:
        return Pulse.dash(gapAfter: gap, level: level);
      case PulseKind.custom:
        return Pulse.custom(units, gapAfter: gap, level: level);
    }
  }
}

/// A group of symbols ('.' short, '-' long) played with a fixed gap.
class SymbolGroup {
  const SymbolGroup(this.symbols, {this.intraGap = 1, this.levels});

  final String symbols;
  final double intraGap;
  final List<double>? levels;
}

/// A named, playable haptic pattern described in units.
class HapticPattern {
  const HapticPattern({
    required this.id,
    required this.name,
    required this.meaning,
    required this.pulses,
    this.symbols = '',
    this.frameGap = 10,
  });

  /// Builds a pattern from symbol groups separated by [groupGap] units.
  factory HapticPattern.fromGroups({
    required String id,
    required String name,
    required String meaning,
    required List<SymbolGroup> groups,
    double groupGap = 6,
    double frameGap = 10,
  }) {
    final pulses = <Pulse>[];
    for (var g = 0; g < groups.length; g++) {
      final group = groups[g];
      for (var i = 0; i < group.symbols.length; i++) {
        final symbol = group.symbols[i];
        final lastInGroup = i == group.symbols.length - 1;
        final gap = lastInGroup ? groupGap : group.intraGap;
        final level = (group.levels != null && i < group.levels!.length)
            ? group.levels![i]
            : 1.0;
        if (symbol == '-') {
          pulses.add(Pulse.dash(gapAfter: gap, level: level));
        } else if (symbol == '.') {
          pulses.add(Pulse.dot(gapAfter: gap, level: level));
        } else {
          throw FormatException('Unknown haptic symbol "$symbol".');
        }
      }
    }
    return HapticPattern(
      id: id,
      name: name,
      meaning: meaning,
      pulses: pulses,
      symbols: groups.map((g) => g.symbols).join(' '),
      frameGap: frameGap,
    );
  }

  final String id;
  final String name;
  final String meaning;
  final List<Pulse> pulses;

  /// Human-readable symbols, groups separated by spaces. '.' short, '-' long.
  final String symbols;

  /// Pause between repetitions of the whole pattern, in units.
  final double frameGap;

  int get pulseCount => pulses.length;
}

/// The final, device-ready output of the adaptive engine.
class RenderedHaptic {
  const RenderedHaptic({
    required this.pattern,
    required this.timings,
    required this.amplitudes,
    required this.frames,
    required this.unitMs,
    required this.dashMs,
    required this.intensity,
    required this.usesAmplitude,
    required this.notes,
  });

  final HapticPattern pattern;

  /// Android waveform timings: [off, on, off, on, ...] in milliseconds.
  final List<int> timings;

  /// Amplitude for every timing segment: 0 for off, 1..255 for on.
  final List<int> amplitudes;

  /// Number of times the pattern repeats.
  final int frames;
  final double unitMs;
  final double dashMs;

  /// Overall intensity 0..1 before per-pulse levels.
  final double intensity;

  /// True when per-pulse amplitude will actually be applied by hardware.
  final bool usesAmplitude;

  /// Plain-language explanation of every adaptation that was applied.
  final List<String> notes;

  int get totalMs => timings.fold(0, (sum, value) => sum + value);

  int get onMs {
    var total = 0;
    for (var i = 1; i < timings.length; i += 2) {
      total += timings[i];
    }
    return total;
  }

  int get pulseCount => timings.length ~/ 2;
}

/// What the current phone can actually do.
class DeviceCapabilities {
  const DeviceCapabilities({
    required this.checked,
    required this.hasVibrator,
    required this.hasAmplitudeControl,
    this.hasFrequencyControl,
    this.sdkInt,
    this.manufacturer,
    this.model,
    this.vibratorCount,
    this.primitives = const {},
    this.nativeProbe = false,
    this.error,
  });

  const DeviceCapabilities.unknown()
      : checked = false,
        hasVibrator = false,
        hasAmplitudeControl = false,
        hasFrequencyControl = null,
        sdkInt = null,
        manufacturer = null,
        model = null,
        vibratorCount = null,
        primitives = const {},
        nativeProbe = false,
        error = null;

  final bool checked;
  final bool hasVibrator;
  final bool hasAmplitudeControl;

  /// Null when Android does not expose this information (most phones).
  final bool? hasFrequencyControl;
  final int? sdkInt;
  final String? manufacturer;
  final String? model;
  final int? vibratorCount;

  /// Android haptic composition primitives (Android 11+): name -> supported.
  final Map<String, bool> primitives;

  /// True when the native MethodChannel probe answered.
  final bool nativeProbe;
  final String? error;

  /// Shortest pulse the motor can render reliably. Phones without amplitude
  /// control usually use older ERM motors that need time to spin up.
  int get minPulseMs => hasAmplitudeControl ? 25 : 60;

  String get deviceName {
    final parts = [manufacturer, model].whereType<String>().join(' ').trim();
    return parts.isEmpty ? 'This device' : parts;
  }

  String get summary {
    if (!checked) return 'Checking vibration hardware...';
    if (!hasVibrator) return 'No vibration motor detected';
    return hasAmplitudeControl
        ? 'Vibration with intensity control'
        : 'Vibration (on/off only, intensity emulated)';
  }
}
