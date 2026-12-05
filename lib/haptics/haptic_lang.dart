import 'dart:math' as math;

import 'haptic_engine.dart';
import 'haptic_models.dart';
import 'haptic_profile.dart';

/// A structured message that HapticLang can turn into touch.
///
/// Example: navigation + left + high urgency + near + confirmation.
class SemanticMessage {
  const SemanticMessage({
    required this.event,
    required this.urgency,
    this.direction,
    this.distance,
    this.confirm = false,
  });

  final HapticEvent event;
  final Urgency urgency;

  /// Required for navigation, ignored for other events.
  final HapticDirection? direction;

  /// Required for navigation unless direction is [HapticDirection.arrived].
  final DistanceBand? distance;

  /// Adds a closing "confirmed" double tap.
  final bool confirm;

  bool get isNavigation => event == HapticEvent.navigation;

  /// Returns a copy with fields that do not apply removed and missing
  /// navigation fields filled with safe defaults.
  SemanticMessage normalized() {
    if (!isNavigation) {
      return SemanticMessage(event: event, urgency: urgency, confirm: confirm);
    }
    final dir = direction ?? HapticDirection.forward;
    return SemanticMessage(
      event: event,
      urgency: urgency,
      direction: dir,
      distance: dir == HapticDirection.arrived
          ? null
          : (distance ?? DistanceBand.medium),
      confirm: confirm,
    );
  }

  /// Machine-readable code, e.g. `HL1|NAV|DIR:L|URG:H|DST:N|CNF:1`.
  String toCode() => HapticLang.encodeSemantic(this);

  String describe() {
    final m = normalized();
    final parts = <String>[m.event.label];
    if (m.isNavigation) {
      parts.add(m.direction!.label.toLowerCase());
      if (m.distance != null) {
        parts.add('${m.distance!.label.toLowerCase()} (${m.distance!.range})');
      }
    }
    parts.add('${m.urgency.label.toLowerCase()} urgency');
    if (m.confirm) parts.add('confirmed');
    return parts.join(' • ');
  }

  @override
  bool operator ==(Object other) {
    if (other is! SemanticMessage) return false;
    final a = normalized();
    final b = other.normalized();
    return a.event == b.event &&
        a.urgency == b.urgency &&
        a.direction == b.direction &&
        a.distance == b.distance &&
        a.confirm == b.confirm;
  }

  @override
  int get hashCode {
    final m = normalized();
    return Object.hash(m.event, m.urgency, m.direction, m.distance, m.confirm);
  }
}

/// One field of a HapticLang frame, for explanations in the UI.
class HapticField {
  const HapticField(this.name, this.value, this.symbols, this.feel);

  final String name;
  final String value;
  final String symbols;
  final String feel;
}

/// Result of decoding raw vibration timings back into meaning.
class PatternDecodeResult {
  const PatternDecodeResult({
    this.message,
    this.text,
    required this.symbols,
    required this.frames,
    required this.consistent,
    this.error,
  });

  final SemanticMessage? message;
  final String? text;

  /// The symbols that were recognised, e.g. `- | ... | .. | ...~near`.
  final String symbols;

  /// Number of repetitions found.
  final int frames;

  /// True when every repetition carried the same symbols.
  final bool consistent;
  final String? error;

  bool get ok => error == null;
}

/// HapticLang: the haptic communication language used by HapticBridge.
///
/// It has two modes:
/// * **Semantic mode** (`HL1|...` codes): structured information such as
///   navigation direction, urgency, distance and confirmation.
/// * **Text mode** (original format): letters as 5-bit codes (`00001` = A),
///   digits as `D0`–`D9`, other characters as `X` + hex, words split by `/`.
class HapticLang {
  static const String version = 'HL1';

  /// Pause between fields of a frame, in units.
  static const double fieldGap = 6;

  /// Pause between repetitions of a frame, in units.
  static const double frameGap = 10;

  // ---------------------------------------------------------------------------
  // TEXT MODE (original encoder/decoder, kept compatible)
  // ---------------------------------------------------------------------------

  static String encode(String input) {
    return input.toUpperCase().runes.map((r) {
      if (r == 32) return '/';

      if (r >= 65 && r <= 90) {
        return (r - 64).toRadixString(2).padLeft(5, '0');
      }

      if (r >= 48 && r <= 57) {
        return 'D${r - 48}';
      }

      return 'X${r.toRadixString(16).toUpperCase()}';
    }).join(' ');
  }

  static String decode(String input) {
    final output = StringBuffer();

    for (final token in input.trim().split(RegExp(r'\s+'))) {
      if (token.isEmpty) continue;

      if (token == '/') {
        output.write(' ');
      } else if (RegExp(r'^[01]{5}$').hasMatch(token)) {
        final n = int.parse(token, radix: 2);

        if (n < 1 || n > 26) {
          throw FormatException(
              'Invalid letter code: $token (must be 00001–11010)');
        }

        output.write(String.fromCharCode(64 + n));
      } else if (RegExp(r'^[Dd][0-9]$').hasMatch(token)) {
        output.write(token.substring(1));
      } else if (RegExp(r'^[Xx][0-9A-Fa-f]{1,6}$').hasMatch(token)) {
        final codePoint = int.parse(token.substring(1), radix: 16);
        if (codePoint > 0x10FFFF) {
          throw FormatException('Invalid character code: $token');
        }
        output.write(String.fromCharCode(codePoint));
      } else {
        throw FormatException('Unknown token: $token');
      }
    }

    return output.toString();
  }

  /// Tactile symbols for one text token.
  /// Letter: 5 pulses, bit 1 = long, bit 0 = short.
  /// Digit:  long + short marker, then the digit as 4 bits (6 pulses).
  /// Other:  three short pulses (the decoder shows "?").
  static String textTokenSymbols(String token) {
    if (RegExp(r'^[01]{5}$').hasMatch(token)) {
      return token.replaceAll('1', '-').replaceAll('0', '.');
    }
    if (RegExp(r'^[Dd][0-9]$').hasMatch(token)) {
      final bits =
          int.parse(token.substring(1)).toRadixString(2).padLeft(4, '0');
      return '-.${bits.replaceAll('1', '-').replaceAll('0', '.')}';
    }
    return '...';
  }

  /// Unit-based playable pattern for a text-mode code.
  static HapticPattern textPattern(String code, {String? label}) {
    final tokens =
        code.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) {
      throw const FormatException('Nothing to play. Encode a message first.');
    }
    // Validate the code first so playback always matches the decoder.
    decode(code);

    final pulses = <Pulse>[];
    for (final token in tokens) {
      if (token == '/') {
        if (pulses.isNotEmpty) {
          pulses[pulses.length - 1] = pulses.last.withGap(9);
        }
        continue;
      }
      final symbols = textTokenSymbols(token);
      for (var i = 0; i < symbols.length; i++) {
        final last = i == symbols.length - 1;
        final gap = last ? 4.0 : 1.0;
        pulses.add(symbols[i] == '-'
            ? Pulse.dash(gapAfter: gap)
            : Pulse.dot(gapAfter: gap));
      }
    }
    if (pulses.isEmpty) {
      throw const FormatException('Nothing to play. Encode a message first.');
    }
    if (pulses.length > 150) {
      throw const FormatException('Message too long. Use a shorter message.');
    }
    return HapticPattern(
      id: 'text',
      name: label ?? 'Text message',
      meaning: label ?? decode(code),
      pulses: pulses,
      symbols:
          tokens.map((t) => t == '/' ? '/' : textTokenSymbols(t)).join(' '),
      frameGap: 16,
    );
  }

  /// Original API: returns an Android vibration pattern for a text code,
  /// rendered with the default profile on a basic motor.
  static List<int> pattern(String code) {
    final rendered = AdaptiveHapticEngine.render(
      textPattern(code),
      AdaptationContext(
        profile: HapticProfile.preset('Normal'),
        environment: EnvironmentMode.normal,
        capabilities: const DeviceCapabilities.unknown(),
        repeatOverride: 1,
      ),
      maxDurationMs: 120000,
    );
    return rendered.timings;
  }

  // ---------------------------------------------------------------------------
  // SEMANTIC MODE
  // ---------------------------------------------------------------------------

  static String encodeSemantic(SemanticMessage input) {
    final m = input.normalized();
    final parts = <String>[version, m.event.code];
    if (m.isNavigation) {
      parts.add('DIR:${m.direction!.code}');
    }
    parts.add('URG:${m.urgency.code}');
    if (m.distance != null) parts.add('DST:${m.distance!.code}');
    parts.add('CNF:${m.confirm ? 1 : 0}');
    return parts.join('|');
  }

  static SemanticMessage decodeSemantic(String code) {
    final parts = code
        .trim()
        .toUpperCase()
        .split('|')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.length < 2 || parts.first != version) {
      throw const FormatException(
        'Not a HapticLang semantic code. It must start with "HL1|".',
      );
    }
    final event = HapticEvent.fromCode(parts[1]);
    if (event == null) {
      throw FormatException('Unknown event "${parts[1]}". '
          'Use NAV, NTF, MSG, WRN or SUC.');
    }

    Urgency? urgency;
    HapticDirection? direction;
    DistanceBand? distance;
    var confirm = false;

    for (final part in parts.skip(2)) {
      final kv = part.split(':');
      if (kv.length != 2) throw FormatException('Invalid field "$part".');
      final key = kv[0];
      final value = kv[1];
      switch (key) {
        case 'URG':
          urgency = Urgency.fromCode(value);
          if (urgency == null) {
            throw FormatException(
                'Unknown urgency "$value". Use L, M, H or E.');
          }
          break;
        case 'DIR':
          direction = HapticDirection.fromCode(value);
          if (direction == null) {
            throw FormatException(
                'Unknown direction "$value". Use L, R, F, U or A.');
          }
          break;
        case 'DST':
          distance = DistanceBand.fromCode(value);
          if (distance == null) {
            throw FormatException('Unknown distance "$value". Use F, M or N.');
          }
          break;
        case 'CNF':
          if (value != '0' && value != '1') {
            throw FormatException('Confirmation must be 0 or 1, not "$value".');
          }
          confirm = value == '1';
          break;
        default:
          throw FormatException('Unknown field "$key".');
      }
    }

    if (urgency == null) {
      throw const FormatException('Missing urgency field (URG:L/M/H/E).');
    }
    if (event == HapticEvent.navigation) {
      if (direction == null) {
        throw const FormatException('Navigation needs a direction (DIR:...).');
      }
      if (direction != HapticDirection.arrived && distance == null) {
        throw const FormatException('Navigation needs a distance (DST:...).');
      }
    }

    return SemanticMessage(
      event: event,
      urgency: urgency,
      direction: direction,
      distance: distance,
      confirm: confirm,
    ).normalized();
  }

  /// The fields of a frame in playback order.
  static List<HapticField> fields(SemanticMessage input) {
    final m = input.normalized();
    return [
      HapticField('Event', m.event.label, m.event.symbols, m.event.feel),
      HapticField(
          'Urgency', m.urgency.label, m.urgency.symbols, m.urgency.feel),
      if (m.isNavigation)
        HapticField(
          'Direction',
          m.direction!.label,
          m.direction!.symbols,
          m.direction!.feel,
        ),
      if (m.distance != null)
        HapticField(
          'Distance',
          m.distance!.label,
          DistanceBand.symbols,
          m.distance!.feel,
        ),
      if (m.confirm)
        const HapticField('Confirm', 'Confirmed', '..', 'Quick double tap'),
    ];
  }

  /// Converts a semantic message into a unit-based pattern.
  static HapticPattern semanticPattern(SemanticMessage input) {
    final m = input.normalized();
    final groups = <SymbolGroup>[
      SymbolGroup(m.event.symbols),
      SymbolGroup(m.urgency.symbols, intraGap: m.urgency.intraGap),
      if (m.isNavigation) SymbolGroup(m.direction!.symbols),
      if (m.distance != null)
        SymbolGroup(DistanceBand.symbols, intraGap: m.distance!.gapUnits),
      if (m.confirm) const SymbolGroup('..'),
    ];
    return HapticPattern.fromGroups(
      id: encodeSemantic(m),
      name: m.isNavigation ? m.direction!.label : m.event.label,
      meaning: m.describe(),
      groups: groups,
      groupGap: fieldGap,
      frameGap: frameGap,
    );
  }

  // ---------------------------------------------------------------------------
  // DECODING RAW VIBRATIONS
  // ---------------------------------------------------------------------------

  /// Splits Android timings into pulses and gaps and estimates the short-pulse
  /// length. Every HapticLang frame contains at least one short pulse.
  static ({List<int> on, List<int> gaps, double unit})? _split(
      List<int> timings) {
    final on = <int>[];
    final gaps = <int>[];
    for (var i = 1; i < timings.length; i++) {
      if (i.isOdd) {
        on.add(timings[i]);
      } else {
        gaps.add(timings[i]);
      }
    }
    if (on.isEmpty || on.any((v) => v <= 0)) return null;
    final unit = on.reduce(math.min).toDouble();
    return (on: on, gaps: gaps, unit: unit);
  }

  /// Splits pulse indexes into groups wherever a gap reaches [threshold] units.
  static List<List<int>> _groupIndexes(
    List<int> indexes,
    List<int> gaps,
    double unit,
    double threshold,
  ) {
    final groups = <List<int>>[];
    var current = <int>[];
    for (final index in indexes) {
      current.add(index);
      final isLast = index == indexes.last;
      if (!isLast && gaps[index] / unit >= threshold) {
        groups.add(current);
        current = <int>[];
      }
    }
    if (current.isNotEmpty) groups.add(current);
    return groups;
  }

  static String _symbolsOf(List<int> group, List<int> on, double unit) =>
      group.map((i) => on[i] / unit >= 1.6 ? '-' : '.').join();

  /// Reads a semantic message back from vibration timings, without knowing
  /// the user's profile, environment or device. Only the *relative* timing is
  /// used, so it works after any adaptation the engine applies.
  static PatternDecodeResult decodeSemanticPattern(List<int> timings) {
    final split = _split(timings);
    if (split == null) {
      return const PatternDecodeResult(
        symbols: '',
        frames: 0,
        consistent: false,
        error: 'No pulses found.',
      );
    }
    final on = split.on;
    final gaps = split.gaps;
    final unit = split.unit;

    final all = List<int>.generate(on.length, (i) => i);
    final frames = _groupIndexes(all, gaps, unit, 8.0);

    SemanticMessage? first;
    String? firstSymbols;
    String? error;
    var consistent = true;

    for (final frame in frames) {
      final groups = _groupIndexes(frame, gaps, unit, 4.2);
      final symbolGroups =
          groups.map((g) => _symbolsOf(g, on, unit)).toList(growable: false);
      String? frameError;
      SemanticMessage? message;

      try {
        if (symbolGroups.length < 2) {
          throw const FormatException(
              'A frame needs at least event and urgency.');
        }
        final event = HapticEvent.values
            .where((e) => e.symbols == symbolGroups[0])
            .firstOrNull;
        if (event == null) {
          throw FormatException('Unknown event symbols "${symbolGroups[0]}".');
        }
        final urgency = Urgency.values
            .where((u) => u.symbols == symbolGroups[1])
            .firstOrNull;
        if (urgency == null) {
          throw FormatException(
              'Unknown urgency symbols "${symbolGroups[1]}".');
        }
        var index = 2;
        HapticDirection? direction;
        DistanceBand? distance;
        if (event == HapticEvent.navigation) {
          if (symbolGroups.length <= index) {
            throw const FormatException('Navigation frame has no direction.');
          }
          direction = HapticDirection.values
              .where((d) => d.symbols == symbolGroups[index])
              .firstOrNull;
          if (direction == null) {
            throw FormatException(
                'Unknown direction symbols "${symbolGroups[index]}".');
          }
          index++;
          if (direction != HapticDirection.arrived) {
            if (symbolGroups.length <= index ||
                symbolGroups[index] != DistanceBand.symbols) {
              throw const FormatException('Navigation frame has no distance.');
            }
            final g = groups[index];
            var gapSum = 0.0;
            for (var i = 0; i < g.length - 1; i++) {
              gapSum += gaps[g[i]];
            }
            final tempo = gapSum / (g.length - 1) / unit;
            distance = tempo < 0.9
                ? DistanceBand.near
                : tempo < 2.1
                    ? DistanceBand.medium
                    : DistanceBand.far;
            index++;
          }
        }
        var confirm = false;
        if (symbolGroups.length > index) {
          if (symbolGroups[index] == '..' && symbolGroups.length == index + 1) {
            confirm = true;
          } else {
            throw FormatException(
                'Unexpected symbols "${symbolGroups.skip(index).join(' ')}".');
          }
        }
        message = SemanticMessage(
          event: event,
          urgency: urgency,
          direction: direction,
          distance: distance,
          confirm: confirm,
        );
      } on FormatException catch (e) {
        frameError = e.message;
      }

      final frameSymbols = symbolGroups.join(' | ');
      if (firstSymbols == null) {
        firstSymbols = frameSymbols;
        first = message;
        error = frameError;
      } else if (frameSymbols != firstSymbols || message != first) {
        consistent = false;
      }
    }

    return PatternDecodeResult(
      message: error == null ? first : null,
      symbols: firstSymbols ?? '',
      frames: frames.length,
      consistent: consistent,
      error: error,
    );
  }

  /// Reads a text-mode message back from vibration timings.
  static PatternDecodeResult decodeTextPattern(List<int> timings) {
    final split = _split(timings);
    if (split == null) {
      return const PatternDecodeResult(
        symbols: '',
        frames: 0,
        consistent: false,
        error: 'No pulses found.',
      );
    }
    final on = split.on;
    final gaps = split.gaps;
    final unit = split.unit;
    final all = List<int>.generate(on.length, (i) => i);
    final frames = _groupIndexes(all, gaps, unit, 12.0);

    String? firstText;
    String? firstSymbols;
    String? error;
    var consistent = true;

    for (final frame in frames) {
      final buffer = StringBuffer();
      final symbolsOut = <String>[];
      String? frameError;
      final letters = _groupIndexes(frame, gaps, unit, 2.2);
      for (var l = 0; l < letters.length; l++) {
        final group = letters[l];
        final symbols = _symbolsOf(group, on, unit);
        symbolsOut.add(symbols);
        if (symbols.length == 5) {
          final value = int.parse(
              symbols.replaceAll('-', '1').replaceAll('.', '0'),
              radix: 2);
          if (value < 1 || value > 26) {
            frameError ??= 'Invalid letter pattern "$symbols".';
          } else {
            buffer.write(String.fromCharCode(64 + value));
          }
        } else if (symbols.length == 6 && symbols.startsWith('-.')) {
          final value = int.parse(
              symbols.substring(2).replaceAll('-', '1').replaceAll('.', '0'),
              radix: 2);
          if (value > 9) {
            frameError ??= 'Invalid digit pattern "$symbols".';
          } else {
            buffer.write(value);
          }
        } else if (symbols == '...') {
          buffer.write('?');
        } else {
          frameError ??= 'Unknown symbol group "$symbols".';
        }
        final isLastLetter = l == letters.length - 1;
        if (!isLastLetter && gaps[group.last] / unit >= 6.0) {
          buffer.write(' ');
          symbolsOut.add('/');
        }
      }
      final text = buffer.toString();
      final symbols = symbolsOut.join(' ');
      if (firstText == null) {
        firstText = text;
        firstSymbols = symbols;
        error = frameError;
      } else if (text != firstText) {
        consistent = false;
      }
    }

    return PatternDecodeResult(
      text: error == null ? firstText : null,
      symbols: firstSymbols ?? '',
      frames: frames.length,
      consistent: consistent,
      error: error,
    );
  }

  /// Pretty symbols: '.' -> '•', '-' -> '▬'.
  static String pretty(String symbols) =>
      symbols.replaceAll('.', '•').replaceAll('-', '▬');
}
