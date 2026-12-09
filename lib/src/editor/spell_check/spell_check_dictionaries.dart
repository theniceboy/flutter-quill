import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

final spellCheckDictionaries = SpellCheckDictionaries();

/// Spell-check word lists, loaded one language at a time on demand ([ensure]) and kept in a small
/// least-recently-used cache. Nothing loads by itself: no dictionary is requested until some text
/// is checked in that language.
class SpellCheckDictionaries {
  SpellCheckDictionaries({this.maxLoaded = 3});

  static const supportedLanguages = [
    'en',
    'es',
    'fr',
    'de',
    'it',
    'pt',
    'nl',
    'ru',
    'ar',
    'da',
    'bg',
    'ca',
    'et',
    'he',
  ];

  /// Upper bound on parsed dictionaries held at once (each is ~15-45 MB of JS heap on web).
  final int maxLoaded;

  // Insertion order = least recently used first.
  final _dictionaries = <String, Map<String, int>>{};
  final _inflight = <String, Future<Map<String, int>?>>{};
  final _failedAt = <String, DateTime>{};
  final _learned = <String>{};
  final _onLoaded = ChangeNotifier();

  /// After a failed load (offline, missing asset) the language is not retried for this long.
  static const retryAfter = Duration(seconds: 30);

  String _assetPrefix = 'assets/dictionaries';

  /// When set, no dictionary asset is requested until this future completes.
  Future<void>? startAfter;

  /// Notifies after a dictionary was added, dropped, or learned words changed.
  Listenable get onLoaded => _onLoaded;

  Set<String> get loadedLanguages => Set.unmodifiable(_dictionaries.keys);
  bool get isLoading => _inflight.isNotEmpty;
  bool containsLanguage(String language) => _dictionaries.containsKey(language);
  bool isLoadingLanguage(String language) => _inflight.containsKey(language);

  /// Number of dictionary assets requested so far (for tests and diagnostics).
  int get requestCount => _requests;
  int _requests = 0;

  void setAssetPrefix(String prefix) {
    _assetPrefix = prefix;
  }

  /// The dictionary for [language] if it is loaded; marks it recently used.
  Map<String, int>? getDictionary(String language) {
    final dict = _dictionaries.remove(language);
    if (dict == null) return null;
    _dictionaries[language] = dict;
    return dict;
  }

  /// True if [word] is in [language]'s dictionary or was learned.
  bool contains(String language, String word) {
    final lower = word.toLowerCase();
    return _learned.contains(lower) || (_dictionaries[language]?.containsKey(lower) ?? false);
  }

  /// Learned words are kept apart from the dictionaries, so they survive evictions and apply to
  /// every language.
  void learnWord(String language, String word) {
    if (_learned.add(word.toLowerCase())) _notify();
  }

  void unlearnWordFromAll(String word) {
    if (_learned.remove(word.toLowerCase())) _notify();
  }

  void applyLearnedWords(List<String> words) {
    final next = words.map((w) => w.toLowerCase()).toSet();
    if (setEquals(next, _learned)) return;
    _learned
      ..clear()
      ..addAll(next);
    _notify();
  }

  /// Loads [language] once; concurrent callers share one request. Returns null when the language
  /// is unsupported or its asset failed (then not retried for [retryAfter]).
  Future<Map<String, int>?> ensure(String language) {
    if (getDictionary(language) case final dict?) return SynchronousFuture(dict);
    if (!supportedLanguages.contains(language)) return SynchronousFuture(null);
    if (_inflight[language] case final pending?) return pending;
    final failed = _failedAt[language];
    if (failed != null && DateTime.now().difference(failed) < retryAfter) {
      return SynchronousFuture(null);
    }
    final future = _load(language);
    _inflight[language] = future;
    return future;
  }

  Future<Map<String, int>?> _load(String language) async {
    try {
      await startAfter?.onError((_, __) {});
      _requests++;
      final data = await rootBundle.load('$_assetPrefix/$language.dic');
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      // A background isolate on native; on web this still runs on the UI thread.
      final dict = await compute(_parseDictionaryBytes, bytes);
      _failedAt.remove(language);
      _dictionaries.remove(language);
      _dictionaries[language] = dict;
      while (_dictionaries.length > maxLoaded) {
        _dictionaries.remove(_dictionaries.keys.first);
      }
      _notify();
      return dict;
    } catch (e) {
      debugPrint('Failed to load dictionary for $language: $e');
      _failedAt[language] = DateTime.now();
      return null;
    } finally {
      _inflight.remove(language);
    }
  }

  @visibleForTesting
  void debugReset() {
    _dictionaries.clear();
    _inflight.clear();
    _failedAt.clear();
    _learned.clear();
    _requests = 0;
    startAfter = null;
  }

  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  void _notify() => _onLoaded.notifyListeners();
}

final _removeDicCharacter = RegExp(r'/(\S+)?');

Map<String, int> _parseDictionaryBytes(Uint8List data) {
  final words = utf8.decode(data);
  final entries = const LineSplitter().convert(words);
  final dict = <String, int>{};
  for (final entry in entries) {
    final clean = entry.replaceAll(_removeDicCharacter, '').trim().toLowerCase();
    if (clean.isNotEmpty) {
      dict[clean] = 1;
    }
  }
  return dict;
}
