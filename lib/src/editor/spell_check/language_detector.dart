import 'dart:math' as math;

import 'language_profiles.dart';

/// Result of [LanguageDetector.detect]. [language] is null when the detector is not confident:
/// callers fall back to a preferred language instead of guessing.
class LanguageGuess {
  const LanguageGuess(this.language, {this.unsupportedScript = false, this.words = 0});

  final String? language;

  /// Most letters are in a script with no dictionary (CJK, Thai, ...): never spell check.
  final bool unsupportedScript;
  final int words;

  bool get confident => language != null;
}

/// Local language detection from character trigrams and function words. Needs no dictionary and
/// sends no text anywhere; profiles come from [languageTrigrams] / [languageStopWords].
class LanguageDetector {
  LanguageDetector._();

  static final instance = LanguageDetector._();

  static const minScore = 0.30;
  static const minMargin = 0.12;

  late final Map<String, Map<String, double>> _tri = _decodeTrigrams();
  late final Map<String, Set<String>> _stops = {
    for (final e in languageStopWords.entries) e.key: e.value.split(' ').toSet(),
  };

  Set<String> get languages => languageTrigrams.keys.toSet();

  static final _letter = RegExp(r'\p{L}', unicode: true);
  static final _token = RegExp(r"[\p{L}']+", unicode: true);

  static Map<String, Map<String, double>> _decodeTrigrams() {
    final out = <String, Map<String, double>>{};
    languageTrigrams.forEach((lang, enc) {
      final weights = <String, double>{};
      for (final pair in enc.split('\u0002')) {
        final i = pair.indexOf('\u0001');
        weights[pair.substring(0, i)] = double.parse(pair.substring(i + 1));
      }
      final norm = math.sqrt(weights.values.fold<double>(0, (a, w) => a + w * w));
      out[lang] = {for (final e in weights.entries) e.key: e.value / norm};
    });
    return out;
  }

  LanguageGuess detect(String text) {
    var letters = 0, known = 0;
    for (final r in text.runes) {
      if (!_letter.hasMatch(String.fromCharCode(r))) continue;
      letters++;
      if (r < 0x250 || (r >= 0x400 && r < 0x500) || (r >= 0x590 && r < 0x700)) known++;
    }
    if (letters == 0) return const LanguageGuess(null);
    if (known < letters * 0.6) return const LanguageGuess(null, unsupportedScript: true);

    final words = _token.allMatches(text.toLowerCase()).map((m) => m.group(0)!).toList();
    if (words.length < 2) return LanguageGuess(null, words: words.length);

    final q = <String, int>{};
    for (final w in words) {
      final s = ' $w ';
      for (var i = 0; i + 3 <= s.length; i++) {
        final t = s.substring(i, i + 3);
        q[t] = (q[t] ?? 0) + 1;
      }
    }
    final qn = math.sqrt(q.values.fold<double>(0, (a, v) => a + v * v));
    String? best, second;
    var bestScore = -1.0, secondScore = -1.0;
    for (final lang in _tri.keys) {
      final p = _tri[lang]!;
      var dot = 0.0;
      q.forEach((t, c) => dot += c * (p[t] ?? 0));
      final cos = qn == 0 ? 0.0 : dot / qn;
      final stops = _stops[lang] ?? const <String>{};
      final stopHits = words.where(stops.contains).length / words.length;
      final score = 0.5 * cos + 0.5 * math.min(1.0, stopHits * 2.5);
      if (score > bestScore) {
        second = best;
        secondScore = bestScore;
        best = lang;
        bestScore = score;
      } else if (score > secondScore) {
        second = lang;
        secondScore = score;
      }
    }
    final margin = bestScore <= 0 ? 0.0 : (bestScore - secondScore) / bestScore;
    if (best == null || second == null || bestScore < minScore || margin < minMargin) {
      return LanguageGuess(null, words: words.length);
    }
    return LanguageGuess(best, words: words.length);
  }
}
