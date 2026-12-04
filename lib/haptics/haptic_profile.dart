import 'haptic_models.dart';

/// Personal haptic preferences. Saved locally with SharedPreferences.
class HapticProfile {
  const HapticProfile({
    required this.preset,
    required this.strength,
    required this.speed,
    required this.extraRepeats,
    required this.style,
    required this.learningAssist,
  });

  /// The original four profile names from the app bar menu are kept as presets.
  static const presetNames = ['Normal', 'Gentle', 'Strong', 'Quick'];

  factory HapticProfile.preset(String name) {
    switch (name) {
      case 'Gentle':
        return const HapticProfile(
          preset: 'Gentle',
          strength: 0.55,
          speed: 1.0,
          extraRepeats: 0,
          style: HapticStyle.smooth,
          learningAssist: true,
        );
      case 'Strong':
        return const HapticProfile(
          preset: 'Strong',
          strength: 1.0,
          speed: 0.9,
          extraRepeats: 0,
          style: HapticStyle.crisp,
          learningAssist: true,
        );
      case 'Quick':
        return const HapticProfile(
          preset: 'Quick',
          strength: 0.8,
          speed: 1.3,
          extraRepeats: 0,
          style: HapticStyle.balanced,
          learningAssist: true,
        );
      default:
        return const HapticProfile(
          preset: 'Normal',
          strength: 0.8,
          speed: 1.0,
          extraRepeats: 0,
          style: HapticStyle.balanced,
          learningAssist: true,
        );
    }
  }

  factory HapticProfile.fromJson(Map<String, dynamic> json) {
    double readDouble(String key, double fallback) {
      final value = json[key];
      return value is num ? value.toDouble() : fallback;
    }

    final base = HapticProfile.preset(json['preset']?.toString() ?? 'Normal');
    return HapticProfile(
      preset: json['preset']?.toString() ?? base.preset,
      strength: readDouble('strength', base.strength).clamp(0.2, 1.0),
      speed: readDouble('speed', base.speed).clamp(0.6, 1.6),
      extraRepeats: ((json['extraRepeats'] as num?)?.toInt() ?? 0).clamp(0, 3),
      style: HapticStyle.fromName(json['style']?.toString()),
      learningAssist: json['learningAssist'] is bool
          ? json['learningAssist'] as bool
          : base.learningAssist,
    );
  }

  /// 'Normal', 'Gentle', 'Strong', 'Quick' or 'Custom'.
  final String preset;

  /// 0.2 – 1.0. Becomes amplitude on supported phones, otherwise pulse length.
  final double strength;

  /// 0.6 – 1.6. Higher is faster (shorter units).
  final double speed;

  /// 0 – 3 extra repetitions of every message.
  final int extraRepeats;
  final HapticStyle style;

  /// Slow patterns down automatically while recognition accuracy is low.
  final bool learningAssist;

  HapticProfile copyWith({
    String? preset,
    double? strength,
    double? speed,
    int? extraRepeats,
    HapticStyle? style,
    bool? learningAssist,
  }) {
    return HapticProfile(
      preset: preset ?? this.preset,
      strength: strength ?? this.strength,
      speed: speed ?? this.speed,
      extraRepeats: extraRepeats ?? this.extraRepeats,
      style: style ?? this.style,
      learningAssist: learningAssist ?? this.learningAssist,
    );
  }

  Map<String, dynamic> toJson() => {
        'preset': preset,
        'strength': strength,
        'speed': speed,
        'extraRepeats': extraRepeats,
        'style': style.name,
        'learningAssist': learningAssist,
      };

  String get speedLabel {
    if (speed < 0.85) return 'Slow';
    if (speed > 1.15) return 'Fast';
    return 'Normal';
  }

  String get summary =>
      '$preset • ${(strength * 100).round()}% strength • $speedLabel speed • '
      '${style.label}${extraRepeats > 0 ? ' • +$extraRepeats repeat' : ''}';
}
