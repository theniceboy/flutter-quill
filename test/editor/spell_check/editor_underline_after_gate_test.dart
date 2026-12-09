import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    spellCheckDictionaries.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/assets',
      (message) async {
        final key = utf8.decode(message!.buffer.asUint8List());
        if (!key.endsWith('.dic')) return null;
        return ByteData.sublistView(utf8.encode('hello\nworld\n'));
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
  });

  testWidgets('an editor mounted before the gate opens underlines the typo once loaded',
      (tester) async {
    final gate = Completer<void>();
    spellCheckDictionaries.startAfter = gate.future;
    final controller = QuillController.basic();
    controller.replaceText(0, 0, 'hello wrold', null);
    late QuillSpellCheckController spell;
    await tester.runAsync(() async {
      spell = QuillSpellCheckController(
        controller: controller,
        prefs: () => const SpellCheckLanguagePrefs(override: 'en'),
        debounce: const Duration(milliseconds: 10),
      );
      // The first check asks for en.dic, which waits for the gate.
      for (var i = 0; i < 100 && !spellCheckDictionaries.isLoadingLanguage('en'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    addTearDown(spell.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: QuillEditor.basic(
          controller: controller,
          config: QuillEditorConfig(spellCheckController: spell),
        ),
      ),
    );
    expect(spellCheckDictionaries.isLoadingLanguage('en'), isTrue);
    expect(_underlinedSpans(tester), isEmpty);

    await tester.runAsync(() async {
      gate.complete();
      for (var i = 0; i < 200 && spell.errors.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();

    expect(_underlinedSpans(tester), ['wrold']);
  });
}

List<String> _underlinedSpans(WidgetTester tester) {
  final found = <String>[];
  for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
    rich.text.visitChildren((span) {
      if (span is TextSpan &&
          span.text != null &&
          span.style?.decoration?.contains(TextDecoration.underline) == true &&
          span.style?.decorationStyle == TextDecorationStyle.wavy) {
        found.add(span.text!);
      }
      return true;
    });
  }
  return found;
}
