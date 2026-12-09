import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';

// Small per-language word lists standing in for assets/dictionaries/<lang>.dic.
const _words = {
  'en': 'we need to book the train tickets before friday and confirm hotel buy milk call mom '
      'remember water plants while are away on holiday meeting moved thursday',
  'fr': 'nous devons réserver les billets de train avant vendredi et confirmer hôtel l acheter du pain '
      'oublie pas arroser plantes pendant que sommes en vacances',
  'es': 'tenemos que reservar los billetes de tren antes del viernes y confirmar el hotel comprar leche '
      'no olvides regar las plantas mientras estamos de vacaciones',
  'de': 'wir müssen die zugtickets vor freitag buchen und das hotel bestätigen',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final requested = <String>[];
  Completer<void>? hold;
  var failing = <String>{};

  setUp(() {
    requested.clear();
    hold = null;
    failing = {};
    spellCheckDictionaries.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/assets',
      (message) async {
        final key = utf8.decode(message!.buffer.asUint8List());
        if (!key.endsWith('.dic')) return null;
        requested.add(key.split('/').last);
        await hold?.future;
        final lang = key.split('/').last.replaceAll('.dic', '');
        if (failing.contains(lang)) throw PlatformException(code: 'offline');
        return ByteData.sublistView(utf8.encode((_words[lang] ?? '').split(' ').join('\n')));
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
  });

  Future<QuillSpellCheckController> mount(
    String text, {
    SpellCheckLanguagePrefs Function()? prefs,
    QuillController? controller,
  }) async {
    final c = controller ?? (QuillController.basic()..replaceText(0, 0, text, null));
    return QuillSpellCheckController(
      controller: c,
      prefs: prefs,
      debounce: const Duration(milliseconds: 10),
    );
  }

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  List<String> words(QuillSpellCheckController s) => s.errors.map((e) => e.word).toList();

  test('creating a controller on empty text requests no dictionary', () async {
    final spell = await mount('');
    addTearDown(spell.dispose);
    await settle();
    expect(requested, isEmpty);
    expect(spellCheckDictionaries.loadedLanguages, isEmpty);
  });

  test('first English edit loads only en.dic and underlines the typo', () async {
    final spell = await mount('We need to book the trian tickets before Friday.');
    addTearDown(spell.dispose);
    await settle();
    expect(requested, ['en.dic']);
    expect(words(spell), ['trian']);
    expect(spell.detectedLanguage, 'en');
  });

  test('French and Spanish paragraphs each load their own dictionary', () async {
    final spell = await mount(
      'Nous devons réserver les billets de trian avant vendredi.\n'
      'Tenemos que reservar los billetes de tren antes del biernes.',
    );
    addTearDown(spell.dispose);
    await settle();
    expect(requested.toSet(), {'fr.dic', 'es.dic'});
    expect(words(spell), ['trian', 'biernes']);
  });

  test('switching the text from English to French switches dictionaries', () async {
    final c = QuillController.basic()..replaceText(0, 0, 'We need to book the train tickets before Fridday.', null);
    final spell = await mount('', controller: c);
    addTearDown(spell.dispose);
    await settle();
    expect(words(spell), ['Fridday']);

    c.replaceText(0, c.document.length - 1, 'Nous devons réserver les billets de train avant vendrdi.', null);
    await settle();
    expect(words(spell), ['vendrdi']);
    expect(requested, ['en.dic', 'fr.dic']);
  });

  test('manual override checks with that dictionary only', () async {
    final spell = await mount(
      'We need to book the train tickets before Friday.',
      prefs: () => const SpellCheckLanguagePrefs(override: 'fr'),
    );
    addTearDown(spell.dispose);
    await settle();
    expect(requested, ['fr.dic']);
    expect(words(spell), isNotEmpty);
  });

  test('off turns spell checking off and loads nothing', () async {
    final spell = await mount('We nede to bok the trian.', prefs: () => const SpellCheckLanguagePrefs(off: true));
    addTearDown(spell.dispose);
    await settle();
    expect(requested, isEmpty);
    expect(spell.errors, isEmpty);
  });

  test('unsupported languages are not checked as English', () async {
    for (final text in [
      'Tarvitsemme junaliput ennen perjantaita ja meidän pitää vahvistaa hotelli.',
      'Musimy zarezerwować bilety na pociąg przed piątkiem i potwierdzić hotel.',
      '我们需要在星期五之前预订火车票并确认酒店。',
    ]) {
      final spell = await mount(text, prefs: () => const SpellCheckLanguagePrefs(uiLanguage: 'en'));
      await settle();
      expect(spell.errors, isEmpty, reason: text);
      spell.dispose();
    }
  });

  test('short text uses the preferred writing language', () async {
    final spell = await mount('comprar lech', prefs: () => const SpellCheckLanguagePrefs(preferred: 'es', uiLanguage: 'en'));
    addTearDown(spell.dispose);
    await settle();
    expect(requested, ['es.dic']);
    expect(words(spell), ['lech']);
  });

  test('short text without a preference falls back to the last confident language of the editor', () async {
    final c = QuillController.basic()..replaceText(0, 0, 'Nous devons réserver les billets de train avant vendredi.', null);
    final spell = await mount('', controller: c, prefs: () => const SpellCheckLanguagePrefs(uiLanguage: 'en'));
    addTearDown(spell.dispose);
    await settle();
    c.replaceText(0, c.document.length - 1, 'acheter du pian', null);
    await settle();
    expect(words(spell), ['pian']);
    expect(requested, ['fr.dic']);
  });

  test('learned words stop underlining and arrive later as a recheck', () async {
    final spell = await mount('We need to book the Instaboard tickets.');
    addTearDown(spell.dispose);
    await settle();
    expect(words(spell), ['Instaboard']);
    spellCheckDictionaries.applyLearnedWords(['instaboard']);
    await settle();
    expect(spell.errors, isEmpty);
  });

  test('concurrent editors share one request per language', () async {
    hold = Completer<void>();
    final a = await mount('We need to book the train tickets before Friday.');
    final b = await mount('Remember to water the plants while we are away.');
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    await settle();
    hold!.complete();
    await settle();
    expect(requested, ['en.dic']);
  });

  test('loaded dictionaries are capped and the least recently used goes first', () async {
    final dicts = SpellCheckDictionaries(maxLoaded: 2);
    await dicts.ensure('en');
    await dicts.ensure('fr');
    dicts.getDictionary('en');
    await dicts.ensure('es');
    expect(dicts.loadedLanguages, {'en', 'es'});
  });

  test('a failed load keeps typing working and is not retried at once', () async {
    failing = {'en'};
    final c = QuillController.basic()..replaceText(0, 0, 'We need to book the trian tickets.', null);
    final spell = await mount('', controller: c);
    addTearDown(spell.dispose);
    await settle();
    c.replaceText(c.document.length - 1, 0, ' More text here.', null);
    await settle();
    expect(spell.errors, isEmpty);
    expect(requested, ['en.dic']);
  });

  test('a result computed for older text is never published', () async {
    hold = Completer<void>();
    final c = QuillController.basic()..replaceText(0, 0, 'We need to book the trian tickets.', null);
    final spell = await mount('', controller: c);
    addTearDown(spell.dispose);
    await settle();
    c.replaceText(0, c.document.length - 1, 'We need to book the train tickets.', null);
    hold!.complete();
    await settle();
    expect(spell.errors, isEmpty);
  });

  test('closing the editor while a dictionary loads does not notify', () async {
    hold = Completer<void>();
    final spell = await mount('We need to book the trian tickets.');
    var notified = false;
    spell.addListener(() => notified = true);
    await settle();
    spell.dispose();
    hold!.complete();
    await settle();
    expect(notified, isFalse);
  });
}
