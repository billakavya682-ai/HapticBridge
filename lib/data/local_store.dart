import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../haptics/haptic_models.dart';
import '../haptics/haptic_profile.dart';
import 'stats.dart';

/// Local persistence with SharedPreferences.
///
/// The original keys (haptic_history, haptic_count, haptic_profile) are kept
/// so existing history and play counts survive this update.
class LocalStore {
  static const _historyKey = 'haptic_history';
  static const _countKey = 'haptic_count';
  static const _profileNameKey = 'haptic_profile';
  static const _profileKey = 'hb_profile_v2';
  static const _environmentKey = 'hb_environment';
  static const _recognitionKey = 'hb_recognition_v1';
  static const _quizKey = 'hb_quiz_v1';
  static const _lessonsKey = 'hb_lessons_v1';
  static const _databaseUrlKey = 'hb_database_url';
  static const _roomKey = 'hb_last_room';
  static const _onboardedKey = 'hb_onboarded';

  static Future<SharedPreferences> get _prefs =>
      SharedPreferences.getInstance();

  // --- Original API ----------------------------------------------------------

  static Future<List<String>> history() async {
    final p = await _prefs;
    return p.getStringList(_historyKey) ?? [];
  }

  static Future<int> count() async {
    final p = await _prefs;
    return p.getInt(_countKey) ?? 0;
  }

  /// Name of the selected preset ('Normal', 'Gentle', 'Strong', 'Quick', 'Custom').
  static Future<String> profile() async {
    final p = await _prefs;
    return p.getString(_profileNameKey) ?? 'Normal';
  }

  static Future<void> setProfile(String value) async {
    await saveProfile(HapticProfile.preset(value));
  }

  /// Adds an activity entry and increments the total play counter.
  /// Returns the new total.
  static Future<int> addHistory(String value) async {
    final p = await _prefs;
    final list = p.getStringList(_historyKey) ?? [];

    list.insert(0, '${DateTime.now()} • $value');

    while (list.length > 50) {
      list.removeLast();
    }

    final total = (p.getInt(_countKey) ?? 0) + 1;

    await p.setStringList(_historyKey, list);
    await p.setInt(_countKey, total);
    return total;
  }

  static Future<void> clearHistory() async {
    final p = await _prefs;
    await p.remove(_historyKey);
    await p.setInt(_countKey, 0);
  }

  // --- Personalisation -------------------------------------------------------

  static Future<HapticProfile> loadProfile() async {
    final p = await _prefs;
    final raw = p.getString(_profileKey);
    if (raw != null) {
      try {
        return HapticProfile.fromJson(
            Map<String, dynamic>.from(jsonDecode(raw) as Map));
      } catch (e) {
        debugPrint('Stored profile unreadable, using preset: $e');
      }
    }
    // First run after the update: migrate the old preset name.
    return HapticProfile.preset(p.getString(_profileNameKey) ?? 'Normal');
  }

  static Future<void> saveProfile(HapticProfile profile) async {
    final p = await _prefs;
    await p.setString(_profileKey, jsonEncode(profile.toJson()));
    await p.setString(_profileNameKey, profile.preset);
  }

  static Future<EnvironmentMode> environment() async {
    final p = await _prefs;
    return EnvironmentMode.fromName(p.getString(_environmentKey));
  }

  static Future<void> setEnvironment(EnvironmentMode mode) async {
    final p = await _prefs;
    await p.setString(_environmentKey, mode.name);
  }

  // --- Learning --------------------------------------------------------------

  static Future<RecognitionStats> recognition() async {
    final p = await _prefs;
    final raw = p.getString(_recognitionKey);
    if (raw == null) return const RecognitionStats.empty();
    try {
      return RecognitionStats.fromJson(
          Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (e) {
      debugPrint('Recognition stats unreadable: $e');
      return const RecognitionStats.empty();
    }
  }

  static Future<void> saveRecognition(RecognitionStats stats) async {
    final p = await _prefs;
    await p.setString(_recognitionKey, jsonEncode(stats.toJson()));
  }

  static Future<QuizStats> quiz() async {
    final p = await _prefs;
    final raw = p.getString(_quizKey);
    if (raw == null) return const QuizStats.empty();
    try {
      return QuizStats.fromJson(
          Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (e) {
      debugPrint('Quiz stats unreadable: $e');
      return const QuizStats.empty();
    }
  }

  static Future<void> saveQuiz(QuizStats stats) async {
    final p = await _prefs;
    await p.setString(_quizKey, jsonEncode(stats.toJson()));
  }

  static Future<Set<String>> lessons() async {
    final p = await _prefs;
    return (p.getStringList(_lessonsKey) ?? const <String>[]).toSet();
  }

  static Future<void> saveLessons(Set<String> lessons) async {
    final p = await _prefs;
    await p.setStringList(_lessonsKey, lessons.toList()..sort());
  }

  static Future<void> resetLearning() async {
    final p = await _prefs;
    await p.remove(_recognitionKey);
    await p.remove(_quizKey);
    await p.remove(_lessonsKey);
  }

  // --- Introduction --------------------------------------------------------

  static Future<bool> onboarded() async {
    final p = await _prefs;
    return p.getBool(_onboardedKey) ?? false;
  }

  static Future<void> setOnboarded() async {
    final p = await _prefs;
    await p.setBool(_onboardedKey, true);
  }

  // --- Cloud settings --------------------------------------------------------

  static Future<String?> databaseUrl() async {
    final p = await _prefs;
    final value = p.getString(_databaseUrlKey)?.trim();
    return (value == null || value.isEmpty) ? null : value;
  }

  static Future<void> setDatabaseUrl(String? url) async {
    final p = await _prefs;
    if (url == null || url.trim().isEmpty) {
      await p.remove(_databaseUrlKey);
    } else {
      await p.setString(_databaseUrlKey, url.trim());
    }
  }

  static Future<String?> lastRoom() async {
    final p = await _prefs;
    return p.getString(_roomKey);
  }

  /// Phone number for the SOS text-message backup (works without internet).
  static Future<String> sosPhone() async {
    final p = await _prefs;
    return p.getString('hb_sos_phone') ?? '';
  }

  static Future<void> setSosPhone(String value) async {
    final p = await _prefs;
    await p.setString('hb_sos_phone', value);
  }

  static Future<void> setLastRoom(String room) async {
    final p = await _prefs;
    await p.setString(_roomKey, room);
  }

  /// Rejoin the last room when the app opens (on unless the user turns it
  /// off). Only used once a room has been joined.
  static Future<bool> autoConnect() async {
    final p = await _prefs;
    return p.getBool('hb_auto_rejoin') ?? true;
  }

  static Future<void> setAutoConnect(bool value) async {
    final p = await _prefs;
    await p.setBool('hb_auto_rejoin', value);
  }
}
