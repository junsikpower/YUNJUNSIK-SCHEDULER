import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/engine/document_payload.dart';

void main() {
  test('large Korean and emoji payload stays intact across chunks', () {
    final text = jsonEncode({
      'text': '한글📖 계획\n' * 100000,
      'archives': [
        {'title': '과거', 'content': '원문'},
      ],
    });
    final chunks = splitPayload(text);
    expect(chunks.length, greaterThan(10));
    expect(chunks.every((c) => utf8.encode(c).length <= 80000), isTrue);
    expect(chunks.join(), text);
    expect(
      decodePayload(chunks, payloadHash(text))['text'],
      '한글📖 계획\n' * 100000,
    );
  });
  test('missing and corrupted chunks fail verification', () {
    final text = jsonEncode({'text': '원문😀' * 100});
    final chunks = splitPayload(text, maxBytes: 100);
    expect(
      () => decodePayload(chunks.sublist(1), payloadHash(text)),
      throwsFormatException,
    );
    expect(
      () => decodePayload([...chunks, 'extra'], payloadHash(text)),
      throwsFormatException,
    );
  });
}
