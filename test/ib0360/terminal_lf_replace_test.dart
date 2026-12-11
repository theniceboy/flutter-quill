import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';
import 'package:flutter_quill/src/delta/delta_diff.dart';
import 'package:flutter_test/flutter_test.dart';

const _body = 'abcdefghijklmnopqrstuv';

QuillController _ctl(Delta d) => QuillController(
      document: Document.fromDelta(d),
      selection: const TextSelection.collapsed(offset: 0),
    );

QuillController _plain() => _ctl(Delta()..insert('$_body\n'));

void _expectConsistent(QuillController c) {
  final doc = c.document;
  final text = doc.toPlainText();
  expect(text.endsWith('\n'), isTrue, reason: 'terminal LF must survive');
  expect(doc.length, text.length);
  final round = Document.fromDelta(Delta.fromJson(doc.toDelta().toJson()));
  expect(round.toPlainText(), text, reason: 'tree and serialized delta must agree');
  expect(round.toDelta().toJson(), doc.toDelta().toJson());
  expect(c.selection.isValid, isTrue);
  expect(c.selection.baseOffset, inInclusiveRange(0, doc.length - 1));
  expect(c.selection.extentOffset, inInclusiveRange(0, doc.length - 1));
}

void _native(QuillController c, TextEditingValue before, TextEditingValue after) {
  final d = getDiff(before.text, after.text, after.selection.extentOffset);
  if (d.deleted.isEmpty && d.inserted.isEmpty) {
    c.updateSelection(after.selection, ChangeSource.local);
  } else {
    c.replaceText(d.start, d.deleted.length, d.inserted, after.selection);
  }
}

void main() {
  group('terminal LF', () {
    test('synthetic doc is 22 chars + terminal LF (len 23)', () {
      final c = _plain();
      expect(c.document.length, 23);
      expect(c.document.toPlainText(), '$_body\n');
    });

    test('native values: selection 20..23, then LF at 22 replaced by one char, caret 23', () {
      final c = _plain();
      const v1 = TextEditingValue(text: '$_body\n', selection: TextSelection(baseOffset: 20, extentOffset: 23));
      const v2 = TextEditingValue(text: '${_body}x', selection: TextSelection.collapsed(offset: 23));
      c.updateSelection(v1.selection, ChangeSource.local);
      _native(c, v1, v2);
      expect(c.document.toPlainText(), '${_body}x\n');
      expect(c.document.length, 24);
      expect(c.selection, const TextSelection.collapsed(offset: 23));
      _expectConsistent(c);
    });

    test('replaceText over the terminal LF with one char, several chars and a CJK char keeps the typed text', () {
      for (final typed in ['x', 'xy', '\u4e2d']) {
        final c = _plain();
        c.replaceText(22, 1, typed, TextSelection.collapsed(offset: 22 + typed.length));
        expect(c.document.toPlainText(), '$_body$typed\n');
        _expectConsistent(c);
      }
    });

    test('normal insertion before the LF is unchanged', () {
      final c = _plain();
      c.replaceText(22, 0, 'x', const TextSelection.collapsed(offset: 23));
      expect(c.document.toPlainText(), '${_body}x\n');
      _expectConsistent(c);
      final m = _plain();
      m.replaceText(5, 0, 'Q', const TextSelection.collapsed(offset: 6));
      expect(m.document.toPlainText(), 'abcdeQfghijklmnopqrstuv\n');
      _expectConsistent(m);
    });

    test('replacing text before the LF is unchanged', () {
      final c = _plain();
      c.replaceText(20, 2, 'x', const TextSelection.collapsed(offset: 21));
      expect(c.document.toPlainText(), 'abcdefghijklmnopqrstx\n');
      _expectConsistent(c);
    });

    test('intentional Enter at the end and Enter replacing the LF both add one line', () {
      final atEnd = _plain();
      atEnd.replaceText(22, 0, '\n', const TextSelection.collapsed(offset: 23));
      expect(atEnd.document.toPlainText(), '$_body\n\n');
      _expectConsistent(atEnd);
      final replacing = _plain();
      replacing.replaceText(22, 1, '\n', const TextSelection.collapsed(offset: 23));
      expect(replacing.document.toPlainText(), '$_body\n\n');
      _expectConsistent(replacing);
    });

    test('a selection through the final LF is replaced up to the LF, text is not dropped', () {
      final c = _plain();
      c.replaceText(20, 3, 'x', const TextSelection.collapsed(offset: 21));
      expect(c.document.toPlainText(), 'abcdefghijklmnopqrstx\n');
      _expectConsistent(c);
      final all = _plain();
      all.replaceText(0, 23, 'x', const TextSelection.collapsed(offset: 1));
      expect(all.document.toPlainText(), 'x\n');
      _expectConsistent(all);
      final del = _plain();
      del.replaceText(20, 3, '', const TextSelection.collapsed(offset: 20));
      expect(del.document.toPlainText(), 'abcdefghijklmnopqrst\n');
      _expectConsistent(del);
    });

    test('an index past the end lands before the final LF', () {
      final c = _plain();
      c.replaceText(23, 0, 'x', const TextSelection.collapsed(offset: 24));
      expect(c.document.toPlainText(), '${_body}x\n');
      c.replaceText(40, 2, 'y', const TextSelection.collapsed(offset: 41));
      expect(c.document.toPlainText(), '${_body}xy\n');
      _expectConsistent(c);
    });

    test('multiline document: only the last line is affected, earlier lines and line breaks stay', () {
      final c = _ctl(Delta()..insert('first line\nsecond line\n$_body\n'));
      final n = c.document.length;
      c.replaceText(n - 1, 1, 'x', TextSelection.collapsed(offset: n));
      expect(c.document.toPlainText(), 'first line\nsecond line\n${_body}x\n');
      _expectConsistent(c);
      final mid = _ctl(Delta()..insert('first line\nsecond line\n$_body\n'));
      mid.replaceText(10, 1, 'x', const TextSelection.collapsed(offset: 11));
      expect(mid.document.toPlainText(), 'first linexsecond line\n$_body\n');
      _expectConsistent(mid);
    });

    test('formatted last line keeps inline and block formatting', () {
      final c = _ctl(Delta()
        ..insert('plain\n')
        ..insert(_body, {'bold': true})
        ..insert('\n', {'header': 1}));
      final n = c.document.length;
      c.replaceText(n - 1, 1, 'x', TextSelection.collapsed(offset: n));
      expect(c.document.toPlainText(), 'plain\n${_body}x\n');
      final last = c.document.toDelta().last;
      expect(last.attributes, {'header': 1}, reason: 'block attribute stays on the final LF');
      expect(last.data, '\n');
      _expectConsistent(c);
    });

    test('list and checklist last line keeps its block attribute', () {
      final c = _ctl(Delta()
        ..insert('item one')
        ..insert('\n', {'list': 'bullet'})
        ..insert('item two')
        ..insert('\n', {'list': 'checked'}));
      final n = c.document.length;
      c.replaceText(n - 1, 1, 'z', TextSelection.collapsed(offset: n));
      expect(c.document.toPlainText(), 'item one\nitem twoz\n');
      expect(c.document.toDelta().last.attributes, {'list': 'checked'});
      _expectConsistent(c);
    });

    test('a pasted delta ending in a line break replaces the selection through the final LF', () {
      final c = _plain();
      c.replaceText(20, 3, Delta()..insert('PQ\n'), const TextSelection.collapsed(offset: 23));
      expect(c.document.toPlainText(), 'abcdefghijklmnopqrstPQ\n');
      _expectConsistent(c);
    });

    test('a pasted delta without a line break replaces up to the final LF', () {
      final c = _plain();
      c.replaceText(20, 3, Delta()..insert('PQ'), const TextSelection.collapsed(offset: 22));
      expect(c.document.toPlainText(), 'abcdefghijklmnopqrstPQ\n');
      _expectConsistent(c);
    });

    test('a range overshooting the end is clamped: string, delta with and without a final line break', () {
      final str = _plain();
      str.replaceText(20, 20, 'x', const TextSelection.collapsed(offset: 21));
      expect(str.document.toPlainText(), 'abcdefghijklmnopqrstx\n');
      _expectConsistent(str);

      final withLf = _plain();
      withLf.replaceText(20, 20, Delta()..insert('PQ\n'), const TextSelection.collapsed(offset: 22));
      expect(withLf.document.toPlainText(), 'abcdefghijklmnopqrstPQ\n');
      _expectConsistent(withLf);

      final noLf = _plain();
      noLf.replaceText(20, 20, Delta()..insert('PQ'), const TextSelection.collapsed(offset: 22));
      expect(noLf.document.toPlainText(), 'abcdefghijklmnopqrstPQ\n');
      _expectConsistent(noLf);

      final far = _plain();
      far.replaceText(40, 5, Delta()..insert('PQ\n'), const TextSelection.collapsed(offset: 23));
      expect(far.document.toPlainText(), '${_body}PQ\n\n');
      _expectConsistent(far);
    });

    test('Document.replace returns a delta that reproduces the document from the original', () {
      final base = Delta()..insert('$_body\n');
      final doc = Document.fromDelta(base);
      final applied = doc.replace(22, 1, 'x');
      final rebuilt = Document.fromDelta(base)..compose(applied, ChangeSource.local);
      expect(rebuilt.toPlainText(), doc.toPlainText());
      expect(rebuilt.toDelta().toJson(), doc.toDelta().toJson());
    });
  });
}
