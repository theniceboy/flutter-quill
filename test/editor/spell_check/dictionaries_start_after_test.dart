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
    spellCheckDictionaries.debugReset();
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

  test('ensure requests no dictionary until startAfter completes', () async {
    final gate = Completer<void>();
    final dictionaries = SpellCheckDictionaries()..startAfter = gate.future;

    final en = dictionaries.ensure('en');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(requested.where((k) => k.endsWith('.dic')), isEmpty);
    expect(dictionaries.isLoadingLanguage('en'), isTrue);

    gate.complete();
    await en;
    expect(dictionaries.containsLanguage('en'), isTrue);
    expect(requested.where((k) => k.endsWith('.dic')), ['assets/dictionaries/en.dic']);
  });

  test('a failed gate still opens loading', () async {
    final gate = Completer<void>();
    final dictionaries = SpellCheckDictionaries()..startAfter = gate.future;

    final en = dictionaries.ensure('en');
    gate.completeError(StateError('boom'));
    await en;
    expect(dictionaries.containsLanguage('en'), isTrue);
  });
}
