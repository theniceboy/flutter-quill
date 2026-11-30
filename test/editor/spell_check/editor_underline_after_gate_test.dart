import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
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
    final spell = (await tester.runAsync(
      () async => QuillSpellCheckController(
        controller: controller,
        supportedLanguages: const ['en'],
      ),
    ))!;
    addTearDown(spell.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: QuillEditor.basic(
          controller: controller,
          config: QuillEditorConfig(spellCheckController: spell),
        ),
      ),
    );
    expect(_underlinedSpans(tester), isEmpty);

    gate.complete();
    await tester.runAsync(() async {
      while (!spellCheckDictionaries.containsLanguage('en')) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 700));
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
