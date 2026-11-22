import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';

class _FixedErrors extends QuillSpellCheckController {
  _FixedErrors(QuillController controller, this._fixed)
      : super(controller: controller, dictionariesLoaded: ValueNotifier(0));

  final List<SpellError> _fixed;

  @override
  List<SpellError> get errors => _fixed;
}

TapGestureRecognizer? _spellRecognizer(InlineSpan root) {
  TapGestureRecognizer? found;
  root.visitChildren((span) {
    if (span is TextSpan && span.recognizer is TapGestureRecognizer) {
      final r = span.recognizer! as TapGestureRecognizer;
      if (r.onSecondaryTapUp != null) found = r;
    }
    return found == null;
  });
  return found;
}

void main() {
  testWidgets('a spell right-click released after the editor unmounted does nothing',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final controller = QuillController.basic();
    controller.replaceText(0, 0, 'helllo wrold', null);
    final spell = _FixedErrors(controller, const [SpellError(0, 6, 'helllo', ['hello'])]);

    await tester.pumpWidget(
      MaterialApp(
        home: QuillEditor.basic(
          controller: controller,
          config: QuillEditorConfig(spellCheckController: spell),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final rich = tester.widgetList<RichText>(find.byType(RichText)).toList();
    final onUp = rich
        .map((r) => _spellRecognizer(r.text))
        .whereType<TapGestureRecognizer>()
        .first
        .onSecondaryTapUp!;

    await tester.pumpWidget(const SizedBox());
    onUp(TapUpDetails(
      kind: PointerDeviceKind.mouse,
      globalPosition: Offset.zero,
    ));
    expect(tester.takeException(), isNull);

    spell.dispose();
    controller.dispose();
  });
}
