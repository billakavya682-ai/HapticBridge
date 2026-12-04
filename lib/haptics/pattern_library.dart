import 'haptic_lang.dart';
import 'haptic_models.dart';

/// The vocabulary of named haptic patterns. Each one has a single meaning and
/// a distinct rhythm, so it can be identified by touch alone.
class HapticPatterns {
  static final shortPulse = HapticPattern.fromGroups(
    id: 'short',
    name: 'Short pulse',
    meaning: 'Information – nothing to do',
    groups: const [SymbolGroup('.')],
  );

  static final longPulse = HapticPattern.fromGroups(
    id: 'long',
    name: 'Long pulse',
    meaning: 'Attention – please look at the phone',
    groups: const [SymbolGroup('-')],
  );

  static final doublePulse = HapticPattern.fromGroups(
    id: 'double',
    name: 'Double pulse',
    meaning: 'New message received',
    groups: const [SymbolGroup('..')],
  );

  static final triplePulse = HapticPattern.fromGroups(
    id: 'triple',
    name: 'Triple pulse',
    meaning: 'Reminder',
    groups: const [SymbolGroup('...')],
  );

  static final success = HapticPattern.fromGroups(
    id: 'success',
    name: 'Success',
    meaning: 'Action completed / confirmed',
    groups: const [
      SymbolGroup('..-', levels: [0.6, 0.8, 1.0]),
    ],
  );

  static final warning = HapticPattern.fromGroups(
    id: 'warning',
    name: 'Warning',
    meaning: 'Caution – check before continuing',
    groups: const [SymbolGroup('-.-')],
  );

  static final emergency = HapticPattern.fromGroups(
    id: 'emergency',
    name: 'Emergency',
    meaning: 'Danger – act immediately',
    groups: const [
      SymbolGroup('......', intraGap: 0.5),
      SymbolGroup('---'),
    ],
    groupGap: 2,
  );

  static HapticPattern _direction(HapticDirection direction, String id) {
    return HapticPattern.fromGroups(
      id: id,
      name: direction.label,
      meaning: 'Navigation: ${direction.label.toLowerCase()}',
      groups: [
        SymbolGroup(HapticEvent.navigation.symbols),
        SymbolGroup(direction.symbols),
      ],
      groupGap: HapticLang.fieldGap,
    );
  }

  static final turnLeft = _direction(HapticDirection.left, 'left');
  static final turnRight = _direction(HapticDirection.right, 'right');
  static final goForward = _direction(HapticDirection.forward, 'forward');
  static final uTurn = _direction(HapticDirection.uTurn, 'uturn');
  static final arrived = _direction(HapticDirection.arrived, 'arrived');

  static final List<HapticPattern> all = [
    shortPulse,
    longPulse,
    doublePulse,
    triplePulse,
    success,
    warning,
    emergency,
    turnLeft,
    turnRight,
    goForward,
    uTurn,
    arrived,
  ];

  static HapticPattern? byId(String id) {
    for (final pattern in all) {
      if (pattern.id == id) return pattern;
    }
    return null;
  }

  /// Pattern for a single field value, used in the grammar lessons.
  static HapticPattern field(String id, String name, String symbols,
      {double intraGap = 1}) {
    return HapticPattern.fromGroups(
      id: id,
      name: name,
      meaning: name,
      groups: [SymbolGroup(symbols, intraGap: intraGap)],
    );
  }
}
