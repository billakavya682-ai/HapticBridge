import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/cloud_service.dart';
import '../data/local_store.dart';
import '../data/stats.dart';
import '../haptics/haptic_engine.dart';
import '../haptics/haptic_lang.dart';
import '../haptics/haptic_models.dart';
import '../haptics/haptic_profile.dart';

enum PlayOutcome { played, visualOnly, error }

/// A pattern that is currently playing (used for the visual pulse indicator).
class Playback {
  const Playback(this.rendered, this.startedAt, this.label);

  final RenderedHaptic rendered;
  final DateTime startedAt;
  final String label;

  DateTime get endsAt =>
      startedAt.add(Duration(milliseconds: rendered.totalMs));

  /// True when the motor is "on" at [now].
  bool isOnAt(DateTime now) {
    var elapsed = now.difference(startedAt).inMilliseconds;
    if (elapsed < 0) return false;
    for (var i = 0; i < rendered.timings.length; i++) {
      elapsed -= rendered.timings[i];
      if (elapsed < 0) return i.isOdd;
    }
    return false;
  }

  double progressAt(DateTime now) {
    final total = rendered.totalMs;
    if (total <= 0) return 1;
    return (now.difference(startedAt).inMilliseconds / total).clamp(0.0, 1.0);
  }
}

/// Shared state for every screen.
class AppState extends ChangeNotifier {
  AppState._();
  static final AppState instance = AppState._();

  bool initialized = false;

  /// False until the first-launch introduction has been completed.
  bool onboarded = true;
  HapticProfile profile = HapticProfile.preset('Normal');
  EnvironmentMode environment = EnvironmentMode.normal;
  DeviceCapabilities capabilities = const DeviceCapabilities.unknown();
  RecognitionStats recognition = const RecognitionStats.empty();
  QuizStats quiz = const QuizStats.empty();
  Set<String> lessons = {};
  int totalPlays = 0;
  List<String> history = [];

  /// Last cloud problem (sign-in, rules). Shown in Lab → Connect.
  String? cloudStatus;

  final ValueNotifier<Playback?> playback = ValueNotifier<Playback?>(null);

  /// Room shown on Home (set by Lab → Connect).
  String? roomId;
  bool roomConnected = false;
  int roomPeers = 0;

  /// Incremented by the Home SOS button; Lab → Connect sends the SOS.
  final ValueNotifier<int> sosRequests = ValueNotifier<int>(0);

  /// True while Lab → Connect is the screen in front of the user, so
  /// messages there can be marked as seen.
  final ValueNotifier<bool> connectOnScreen = ValueNotifier<bool>(false);

  void updateRoom({String? id, required bool connected, int peers = 0}) {
    if (roomId == id && roomConnected == connected && roomPeers == peers) {
      return;
    }
    roomId = id;
    roomConnected = connected;
    roomPeers = peers;
    notifyListeners();
  }

  void requestSos() => sosRequests.value++;
  Timer? _playbackTimer;

  CloudService get cloud => CloudService.instance;
  bool get firebaseReady => cloud.ready;

  Future<void> init({bool firebaseReady = false, String? firebaseError}) async {
    await cloud.init(firebaseReady: firebaseReady, error: firebaseError);
    try {
      profile = await LocalStore.loadProfile();
      environment = await LocalStore.environment();
      recognition = await LocalStore.recognition();
      quiz = await LocalStore.quiz();
      lessons = await LocalStore.lessons();
      totalPlays = await LocalStore.count();
      history = await LocalStore.history();
      onboarded = await LocalStore.onboarded();
    } catch (e) {
      debugPrint('Local data could not be loaded: $e');
    }
    initialized = true;
    notifyListeners();

    // Hardware detection and sign-in run in the background.
    unawaited(refreshCapabilities());
    if (firebaseReady) {
      unawaited(_signInInBackground());
    } else {
      cloudStatus = 'Firebase not initialised'
          '${firebaseError != null ? ': $firebaseError' : ''}';
    }
  }

  Future<void> _signInInBackground() async {
    try {
      await cloud.ensureSignedIn();
      cloudStatus = null;
    } catch (e) {
      cloudStatus = e.toString();
    }
    notifyListeners();
  }

  Future<void> refreshCapabilities() async {
    capabilities = await HapticEngine.detectCapabilities();
    notifyListeners();
  }

  // --- Adaptation ------------------------------------------------------------

  /// Learning assist: while recent recognition accuracy is low, patterns are
  /// played more slowly; once the user is fluent they are played faster.
  double get learningFactor {
    if (!profile.learningAssist) return 1.0;
    final recent = recognition.recentAccuracy(20);
    if (recent == null || recognition.log.length < 10) return 1.0;
    if (recent < 60) return 1.25;
    if (recent < 80) return 1.1;
    if (recent >= 90) return 0.9;
    return 1.0;
  }

  String get learningExplanation {
    if (!profile.learningAssist) return 'Learning assist is off.';
    final recent = recognition.recentAccuracy(20);
    if (recent == null || recognition.log.length < 10) {
      return 'Answer at least 10 recognition questions to activate '
          'learning assist (${recognition.log.length}/10 so far).';
    }
    final factor = learningFactor;
    final pct = recent.toStringAsFixed(0);
    if (factor > 1) {
      return 'Recent accuracy is $pct%, so patterns are played '
          '${((factor - 1) * 100).round()}% slower to make them easier to feel.';
    }
    if (factor < 1) {
      return 'Recent accuracy is $pct%, so patterns are played 10% faster.';
    }
    return 'Recent accuracy is $pct%, so standard speed is used.';
  }

  AdaptationContext contextFor({
    Urgency? urgency,
    EnvironmentMode? environment,
    int? repeats,
    double? strength,
  }) {
    return AdaptationContext(
      profile: profile,
      environment: environment ?? this.environment,
      capabilities: capabilities,
      urgency: urgency,
      learningFactor: learningFactor,
      repeatOverride: repeats,
      strengthOverride: strength,
    );
  }

  RenderedHaptic render(
    HapticPattern pattern, {
    Urgency? urgency,
    EnvironmentMode? environment,
    int? repeats,
    double? strength,
    int maxDurationMs = AdaptiveHapticEngine.maxTotalMs,
  }) {
    return AdaptiveHapticEngine.render(
      pattern,
      contextFor(
        urgency: urgency,
        environment: environment,
        repeats: repeats,
        strength: strength,
      ),
      maxDurationMs: maxDurationMs,
    );
  }

  RenderedHaptic renderMessage(SemanticMessage message, {int? repeats}) {
    return render(
      HapticLang.semanticPattern(message),
      urgency: message.normalized().urgency,
      repeats: repeats,
    );
  }

  // --- Playback --------------------------------------------------------------

  /// Plays an already rendered pattern, shows it visually and logs it.
  Future<PlayOutcome> playRendered(
    RenderedHaptic rendered,
    String label, {
    bool log = true,
  }) async {
    _startVisual(rendered, label);
    var outcome = PlayOutcome.visualOnly;
    if (!capabilities.checked) await refreshCapabilities();
    if (capabilities.hasVibrator) {
      try {
        await HapticEngine.playRendered(rendered);
        outcome = PlayOutcome.played;
      } catch (e) {
        debugPrint('Vibration error: $e');
        outcome = PlayOutcome.error;
      }
    }
    if (log) await _log(label);
    return outcome;
  }

  Future<PlayOutcome> play(
    HapticPattern pattern,
    String label, {
    Urgency? urgency,
    int? repeats,
    double? strength,
    bool log = true,
  }) {
    final rendered = render(
      pattern,
      urgency: urgency,
      repeats: repeats,
      strength: strength,
    );
    return playRendered(rendered, label, log: log);
  }

  Future<PlayOutcome> playMessage(
    SemanticMessage message,
    String label, {
    int? repeats,
    bool log = true,
  }) {
    return playRendered(renderMessage(message, repeats: repeats), label,
        log: log);
  }

  Future<void> stop() async {
    _playbackTimer?.cancel();
    playback.value = null;
    await HapticEngine.stop();
  }

  void _startVisual(RenderedHaptic rendered, String label) {
    _playbackTimer?.cancel();
    final current = Playback(rendered, DateTime.now(), label);
    playback.value = current;
    _playbackTimer = Timer(Duration(milliseconds: rendered.totalMs + 150), () {
      if (identical(playback.value, current)) playback.value = null;
    });
  }

  Future<void> _log(String label) async {
    try {
      totalPlays = await LocalStore.addHistory(label);
      history = await LocalStore.history();
      notifyListeners();
      unawaited(cloud.logActivity(label, totalPlays));
    } catch (e) {
      debugPrint('History not saved: $e');
    }
  }

  /// Adds an activity entry without playing anything (e.g. sent messages).
  Future<void> logActivity(String label) => _log(label);

  // --- Personalisation -------------------------------------------------------

  Future<void> updateProfile(HapticProfile value) async {
    profile = value;
    notifyListeners();
    await LocalStore.saveProfile(value);
  }

  Future<void> applyPreset(String name) =>
      updateProfile(HapticProfile.preset(name).copyWith(
        learningAssist: profile.learningAssist,
      ));

  Future<void> setEnvironment(EnvironmentMode mode) async {
    environment = mode;
    notifyListeners();
    await LocalStore.setEnvironment(mode);
  }

  // --- Learning --------------------------------------------------------------

  Future<void> recordRecognition(RecognitionEntry entry) async {
    recognition = recognition.record(entry);
    notifyListeners();
    await LocalStore.saveRecognition(recognition);
    unawaited(_syncLearning());
  }

  Future<void> recordQuizAnswer(bool correct) async {
    quiz = quiz.answer(correct);
    notifyListeners();
    await LocalStore.saveQuiz(quiz);
  }

  Future<void> recordQuizRun(int score, int total) async {
    quiz = quiz.finishRun(score, total);
    notifyListeners();
    await LocalStore.saveQuiz(quiz);
    unawaited(_syncLearning());
  }

  Future<void> markLesson(String id) async {
    if (lessons.contains(id)) return;
    lessons = {...lessons, id};
    notifyListeners();
    await LocalStore.saveLessons(lessons);
  }

  Future<void> _syncLearning() {
    return cloud.syncLearning({
      'recognition_attempts': recognition.total.attempts,
      'recognition_correct': recognition.total.correct,
      'quiz_attempts': quiz.answers.attempts,
      'quiz_correct': quiz.answers.correct,
    });
  }

  Future<void> clearHistory() async {
    await LocalStore.clearHistory();
    totalPlays = 0;
    history = [];
    notifyListeners();
  }

  Future<void> resetLearning() async {
    await LocalStore.resetLearning();
    recognition = const RecognitionStats.empty();
    quiz = const QuizStats.empty();
    lessons = {};
    notifyListeners();
  }

  Future<void> completeOnboarding() async {
    onboarded = true;
    notifyListeners();
    await LocalStore.setOnboarded();
  }

  void reportCloudStatus(String? value) {
    cloudStatus = value;
    notifyListeners();
  }
}
