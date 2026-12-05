/// Learning statistics. Every number shown in Insights comes from here, and
/// everything here comes from real answers recorded on this device.
library;

class Tally {
  const Tally(this.attempts, this.correct);

  const Tally.empty()
      : attempts = 0,
        correct = 0;

  factory Tally.fromJson(Object? json) {
    if (json is List && json.length == 2) {
      return Tally(
        (json[0] as num?)?.toInt() ?? 0,
        (json[1] as num?)?.toInt() ?? 0,
      );
    }
    return const Tally.empty();
  }

  final int attempts;
  final int correct;

  Tally add(bool isCorrect) =>
      Tally(attempts + 1, correct + (isCorrect ? 1 : 0));

  /// Recognition Accuracy = (Correct Answers / Total Attempts) × 100.
  /// Null when there are no attempts (shown as "–", never as a fake 0%).
  double? get accuracy => attempts == 0 ? null : correct / attempts * 100;

  List<int> toJson() => [attempts, correct];
}

/// One answered recognition question.
class RecognitionEntry {
  const RecognitionEntry({
    required this.time,
    required this.category,
    required this.item,
    required this.answer,
    required this.correct,
    required this.responseMs,
  });

  factory RecognitionEntry.fromJson(Map<String, dynamic> json) {
    return RecognitionEntry(
      time: DateTime.fromMillisecondsSinceEpoch(
          (json['t'] as num?)?.toInt() ?? 0),
      category: json['c']?.toString() ?? 'pattern',
      item: json['i']?.toString() ?? '',
      answer: json['a']?.toString() ?? '',
      correct: json['ok'] == true,
      responseMs: (json['ms'] as num?)?.toInt() ?? 0,
    );
  }

  final DateTime time;
  final String category;
  final String item;
  final String answer;
  final bool correct;
  final int responseMs;

  Map<String, dynamic> toJson() => {
        't': time.millisecondsSinceEpoch,
        'c': category,
        'i': item,
        'a': answer,
        'ok': correct,
        'ms': responseMs,
      };
}

class RecognitionStats {
  const RecognitionStats({
    required this.total,
    required this.categories,
    required this.items,
    required this.log,
  });

  const RecognitionStats.empty()
      : total = const Tally.empty(),
        categories = const {},
        items = const {},
        log = const [];

  factory RecognitionStats.fromJson(Map<String, dynamic> json) {
    Map<String, Tally> readMap(Object? raw) {
      final out = <String, Tally>{};
      if (raw is Map) {
        raw.forEach((k, v) => out[k.toString()] = Tally.fromJson(v));
      }
      return out;
    }

    final rawLog = json['log'];
    return RecognitionStats(
      total: Tally.fromJson(json['total']),
      categories: readMap(json['categories']),
      items: readMap(json['items']),
      log: rawLog is List
          ? rawLog
              .whereType<Map>()
              .map((e) =>
                  RecognitionEntry.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
    );
  }

  static const int maxLog = 300;

  final Tally total;
  final Map<String, Tally> categories;

  /// Keyed by "category:item", e.g. "direction:left".
  final Map<String, Tally> items;

  /// Most recent answers, oldest first (capped at [maxLog]).
  final List<RecognitionEntry> log;

  RecognitionStats record(RecognitionEntry entry) {
    final newCategories = Map<String, Tally>.from(categories);
    newCategories[entry.category] =
        (newCategories[entry.category] ?? const Tally.empty())
            .add(entry.correct);
    final key = '${entry.category}:${entry.item}';
    final newItems = Map<String, Tally>.from(items);
    newItems[key] = (newItems[key] ?? const Tally.empty()).add(entry.correct);
    final newLog = [...log, entry];
    if (newLog.length > maxLog) newLog.removeRange(0, newLog.length - maxLog);
    return RecognitionStats(
      total: total.add(entry.correct),
      categories: newCategories,
      items: newItems,
      log: newLog,
    );
  }

  /// Accuracy over the most recent [count] answers.
  double? recentAccuracy([int count = 20]) {
    if (log.isEmpty) return null;
    final recent = log.length > count ? log.sublist(log.length - count) : log;
    final correct = recent.where((e) => e.correct).length;
    return correct / recent.length * 100;
  }

  /// Learning curve: accuracy of each consecutive block of [size] answers.
  List<double> blocks([int size = 10]) {
    final out = <double>[];
    for (var start = 0; start + size <= log.length; start += size) {
      final block = log.sublist(start, start + size);
      out.add(block.where((e) => e.correct).length / size * 100);
    }
    final rest = log.length % size;
    if (rest >= 3) {
      final block = log.sublist(log.length - rest);
      out.add(block.where((e) => e.correct).length / rest * 100);
    }
    return out;
  }

  int? get averageResponseMs {
    final valid = log.where((e) => e.responseMs > 0).toList();
    if (valid.isEmpty) return null;
    return valid.fold<int>(0, (s, e) => s + e.responseMs) ~/ valid.length;
  }

  /// Items answered at least 5 times with at least 80% accuracy.
  List<String> get masteredItems => items.entries
      .where((e) => e.value.attempts >= 5 && (e.value.accuracy ?? 0) >= 80)
      .map((e) => e.key)
      .toList();

  Map<String, dynamic> toJson() => {
        'total': total.toJson(),
        'categories': categories.map((k, v) => MapEntry(k, v.toJson())),
        'items': items.map((k, v) => MapEntry(k, v.toJson())),
        'log': log.map((e) => e.toJson()).toList(),
      };
}

class QuizStats {
  const QuizStats({
    required this.answers,
    required this.runs,
    required this.bestScore,
    required this.bestTotal,
  });

  const QuizStats.empty()
      : answers = const Tally.empty(),
        runs = 0,
        bestScore = 0,
        bestTotal = 0;

  factory QuizStats.fromJson(Map<String, dynamic> json) => QuizStats(
        answers: Tally.fromJson(json['answers']),
        runs: (json['runs'] as num?)?.toInt() ?? 0,
        bestScore: (json['bestScore'] as num?)?.toInt() ?? 0,
        bestTotal: (json['bestTotal'] as num?)?.toInt() ?? 0,
      );

  /// Every quiz question answered.
  final Tally answers;

  /// Completed quiz runs.
  final int runs;
  final int bestScore;
  final int bestTotal;

  QuizStats answer(bool correct) => QuizStats(
        answers: answers.add(correct),
        runs: runs,
        bestScore: bestScore,
        bestTotal: bestTotal,
      );

  QuizStats finishRun(int score, int total) {
    final better = bestTotal == 0 || score / total > bestScore / bestTotal;
    return QuizStats(
      answers: answers,
      runs: runs + 1,
      bestScore: better ? score : bestScore,
      bestTotal: better ? total : bestTotal,
    );
  }

  Map<String, dynamic> toJson() => {
        'answers': answers.toJson(),
        'runs': runs,
        'bestScore': bestScore,
        'bestTotal': bestTotal,
      };
}
