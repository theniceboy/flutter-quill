import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final requested = <String>[];

  setUp(() {
    requested.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
      'flutter/assets',
      (message) async {
        final key = utf8.decode(message!.buffer.asUint8List());
        requested.add(key);
        if (!key.endsWith('.dic')) return null;
        return ByteData.sublistView(utf8.encode('hello\nworld\n'));
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
  });

  test('loadAll requests no dictionary until startAfter completes', () async {
    final gate = Completer<void>();
    final dictionaries = SpellCheckDictionaries()..startAfter = gate.future;

    final all = dictionaries.loadAll();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(requested.where((k) => k.endsWith('.dic')), isEmpty);
    expect(dictionaries.isReady, isFalse);

    gate.complete();
    await all;
    expect(dictionaries.loadedLanguages,
        SpellCheckDictionaries.supportedLanguages.toSet());
    expect(requested.where((k) => k.endsWith('.dic')), isNotEmpty);
  });

  test('loadLanguage also waits for startAfter', () async {
    final gate = Completer<void>();
    final dictionaries = SpellCheckDictionaries()..startAfter = gate.future;

    final en = dictionaries.loadLanguage('en');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(requested.where((k) => k.endsWith('.dic')), isEmpty);
    expect(dictionaries.isLoading, isTrue);

    gate.complete();
    await en;
    expect(dictionaries.containsLanguage('en'), isTrue);
  });

  test('a failed gate still opens loading', () async {
    final gate = Completer<void>();
    final dictionaries = SpellCheckDictionaries()..startAfter = gate.future;

    final en = dictionaries.loadLanguage('en');
    gate.completeError(StateError('boom'));
    await en;
    expect(dictionaries.containsLanguage('en'), isTrue);
  });

  test('a controller started before the gate opens gets its errors afterwards',
      () async {
    final gate = Completer<void>();
    spellCheckDictionaries.startAfter = gate.future;
    final controller = QuillController.basic();
    controller.replaceText(0, 0, 'hello wrold', null);

    final spell = QuillSpellCheckController(
      controller: controller,
      supportedLanguages: const ['en'],
    );
    addTearDown(spell.dispose);

    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(spell.errors, isEmpty);
    expect(requested.where((k) => k.endsWith('.dic')), isEmpty);

    gate.complete();
    while (spellCheckDictionaries.loadedLanguages.length <
        SpellCheckDictionaries.supportedLanguages.length) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(spell.errors.map((e) => e.word), ['wrold']);
  });
}
