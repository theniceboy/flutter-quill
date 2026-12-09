import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show TextSelection;

import '../../controller/quill_controller.dart';
import 'language_detector.dart';
import 'spell_check_dictionaries.dart';

class SpellError {
  final int offset;
  final int length;
  final String word;
  final List<String> suggestions;

  const SpellError(this.offset, this.length, this.word, this.suggestions);

  @override
  bool operator ==(Object other) =>
      other is SpellError &&
      other.offset == offset &&
      other.length == length &&
      other.word == word &&
      listEquals(other.suggestions, suggestions);

  @override
  int get hashCode => Object.hash(offset, length, word, Object.hashAll(suggestions));
}

/// Where the language preferences for spell checking come from. [override] null = automatic;
/// [off] turns spell checking off. [preferred] is the user's writing language, [uiLanguage] the
/// app's; both are only used for text too short or unclear to detect.
class SpellCheckLanguagePrefs {
  const SpellCheckLanguagePrefs({this.override, this.off = false, this.preferred, this.uiLanguage});

  final String? override;
  final bool off;
  final String? preferred;
  final String? uiLanguage;
}

/// Checks a Quill document paragraph by paragraph. Each paragraph's language comes from, in order:
/// the manual override; a confident local detection; else (short or unclear text) the preferred
/// writing language, the language last confidently detected in this editor, the UI language.
/// A fallback only underlines when its dictionary knows at least [minFallbackCoverage] of the
/// paragraph's words, except the writing language or the editor's last language on a paragraph of
/// up to [shortWords] words; so text in an unsupported language is never checked as English. Only
/// the dictionaries those paragraphs need are loaded, on demand.
class QuillSpellCheckController extends ChangeNotifier {
  QuillSpellCheckController({
    required QuillController controller,
    this.prefs,
    SpellCheckDictionaries? dictionaries,
    Listenable? dictionariesLoaded,
    this.onLearnWord,
    this.debounce = const Duration(milliseconds: 500),
  })  : _controller = controller,
        _dicts = dictionaries ?? spellCheckDictionaries {
    _subscription = _controller.changes.listen((_) => _scheduleCheck());
    _dictionariesLoaded = dictionariesLoaded ?? _dicts.onLoaded;
    _dictionariesLoaded.addListener(_scheduleCheck);
    _scheduleCheck();
  }

  final QuillController _controller;
  final SpellCheckDictionaries _dicts;

  /// Read on every check, so a changed setting applies at the next check ([recheck]).
  final SpellCheckLanguagePrefs Function()? prefs;
  final void Function(String word)? onLearnWord;
  final Duration debounce;
  late final Listenable _dictionariesLoaded;
  StreamSubscription? _subscription;
  Timer? _debounce;
  int _generation = 0;
  bool _disposed = false;

  QuillController get controller => _controller;

  List<SpellError> _errors = const [];
  List<SpellError> get errors => _errors;

  String? _lastConfident;

  /// The language of the last checked paragraph that has words, or null when nothing was checked.
  String? get detectedLanguage => _detectedLanguage;
  String? _detectedLanguage;

  static final _wordPattern = RegExp(
    r"[a-zA-Z\u00C0-\u024F\u0400-\u04FF\u0590-\u05FF\u0600-\u06FF\uAC00-\uD7AF']+",
  );
  static const _alphabet = 'abcdefghijklmnopqrstuvwxyz';
  /// Word lists hold many foreign words (French "le", "avant" are in en.dic), so a guessed
  /// language must know most of the words before it underlines the rest.
  static const minFallbackCoverage = 0.8;
  static const shortWords = 3;

  /// Checks again now-ish, e.g. after the language setting changed.
  void recheck() => _scheduleCheck();

  void _scheduleCheck() {
    if (_disposed) return;
    _generation++;
    _debounce?.cancel();
    _debounce = Timer(debounce, _runCheck);
  }

  Future<void> _runCheck() async {
    if (_disposed) return;
    final gen = _generation;
    final text = _controller.document.toPlainText();
    final p = prefs?.call() ?? const SpellCheckLanguagePrefs();
    if (p.off) return _publish(gen, const [], null);

    final plans = _plan(text, p);
    final needed = plans.map((e) => e.language).whereType<String>().toSet();
    if (needed.isEmpty) return _publish(gen, const [], null);

    final dicts = <String, Map<String, int>>{};
    final missing = <String>[];
    for (final lang in needed) {
      final d = _dicts.getDictionary(lang);
      if (d != null) {
        dicts[lang] = d;
      } else {
        missing.add(lang);
      }
    }
    // Check what can be checked now; a finished load notifies onLoaded, which schedules a fresh
    // check, so a result computed for older text is never published.
    for (final lang in missing) {
      unawaited(_dicts.ensure(lang));
    }

    final out = <SpellError>[];
    String? shown;
    for (final plan in plans) {
      final lang = plan.language;
      if (lang == null) continue;
      final dict = dicts[lang];
      if (dict == null) continue;
      if (plan.gated && _coverage(plan.words, lang) < minFallbackCoverage) continue;
      shown ??= lang;
      for (final match in plan.words) {
        final word = match.group(0)!;
        if (word.length < 2) continue;
        if (_dicts.contains(lang, word)) continue;
        final lower = word.toLowerCase();
        out.add(SpellError(plan.start + match.start, word.length, word, _generateSuggestions(lower, dict)));
      }
    }
    _publish(gen, out, shown);
  }

  void _publish(int gen, List<SpellError> errors, String? language) {
    if (_disposed || gen != _generation) return;
    _detectedLanguage = language;
    if (listEquals(_errors, errors)) return;
    _errors = errors;
    notifyListeners();
  }

  List<_ParagraphPlan> _plan(String text, SpellCheckLanguagePrefs p) {
    final plans = <_ParagraphPlan>[];
    var start = 0;
    for (final para in text.split('\n')) {
      final words = _wordPattern.allMatches(para).toList();
      if (words.isNotEmpty) {
        plans.add(_choose(para, start, words, p));
      }
      start += para.length + 1;
    }
    return plans;
  }

  _ParagraphPlan _choose(String para, int start, List<RegExpMatch> words, SpellCheckLanguagePrefs p) {
    bool supported(String? l) => l != null && SpellCheckDictionaries.supportedLanguages.contains(l);
    if (supported(p.override)) return _ParagraphPlan(start, words, p.override, gated: false);
    final guess = LanguageDetector.instance.detect(para);
    if (guess.unsupportedScript) return _ParagraphPlan(start, words, null, gated: false);
    if (supported(guess.language)) {
      _lastConfident = guess.language;
      return _ParagraphPlan(start, words, guess.language, gated: false);
    }
    final short = words.length <= shortWords;
    for (final l in [p.preferred, _lastConfident]) {
      if (supported(l)) return _ParagraphPlan(start, words, l, gated: !short);
    }
    if (supported(p.uiLanguage)) return _ParagraphPlan(start, words, p.uiLanguage, gated: true);
    return _ParagraphPlan(start, words, null, gated: true);
  }

  double _coverage(List<RegExpMatch> words, String lang) {
    var n = 0, known = 0;
    for (final m in words) {
      final w = m.group(0)!;
      if (w.length < 2) continue;
      n++;
      if (_dicts.contains(lang, w)) known++;
    }
    return n == 0 ? 0 : known / n;
  }

  List<String> _generateSuggestions(String word, Map<String, int> dictionary) {
    final candidates = <String>{};

    for (var i = 0; i <= word.length; i++) {
      if (i < word.length) {
        candidates.add(word.substring(0, i) + word.substring(i + 1));
      }
      for (var c = 0; c < _alphabet.length; c++) {
        candidates.add(word.substring(0, i) + _alphabet[c] + word.substring(i));
        if (i < word.length) {
          candidates.add(
            word.substring(0, i) + _alphabet[c] + word.substring(i + 1),
          );
        }
      }
      if (i < word.length - 1) {
        candidates.add(
          word.substring(0, i) + word[i + 1] + word[i] + word.substring(i + 2),
        );
      }
    }

    final results = candidates.where((c) => dictionary.containsKey(c)).toList();

    if (results.length < 5) {
      final dist2 = <String>{};
      for (final c1 in results.take(10)) {
        for (var i = 0; i <= c1.length; i++) {
          if (i < c1.length) {
            dist2.add(c1.substring(0, i) + c1.substring(i + 1));
          }
          for (var c = 0; c < _alphabet.length; c++) {
            dist2.add(c1.substring(0, i) + _alphabet[c] + c1.substring(i));
            if (i < c1.length) {
              dist2.add(
                c1.substring(0, i) + _alphabet[c] + c1.substring(i + 1),
              );
            }
          }
          if (i < c1.length - 1) {
            dist2.add(
              c1.substring(0, i) + c1[i + 1] + c1[i] + c1.substring(i + 2),
            );
          }
        }
      }
      for (final c in dist2) {
        if (dictionary.containsKey(c) && !results.contains(c)) {
          results.add(c);
        }
      }
    }

    if (results.length > 5) results.length = 5;
    return results;
  }

  void learnWord(SpellError error) {
    final word = error.word.toLowerCase();
    _dicts.learnWord(_detectedLanguage ?? 'en', word);
    onLearnWord?.call(word);
    _errors = _errors.where((e) => e.word.toLowerCase() != word).toList();
    notifyListeners();
  }

  void replaceWord(SpellError error, String replacement) {
    final lengthDiff = replacement.length - error.length;
    _errors = _errors
        .where((e) => e != error)
        .map(
          (e) => e.offset > error.offset
              ? SpellError(
                  e.offset + lengthDiff,
                  e.length,
                  e.word,
                  e.suggestions,
                )
              : e,
        )
        .toList();
    notifyListeners();

    _controller.replaceText(
      error.offset,
      error.length,
      replacement,
      TextSelection.collapsed(offset: error.offset + replacement.length),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _debounce?.cancel();
    _subscription?.cancel();
    _dictionariesLoaded.removeListener(_scheduleCheck);
    super.dispose();
  }
}

class _ParagraphPlan {
  _ParagraphPlan(this.start, this.words, this.language, {required this.gated});

  final int start;
  final List<RegExpMatch> words;
  final String? language;

  /// Underline only if the dictionary knows enough of the words (a guessed language).
  final bool gated;
}
