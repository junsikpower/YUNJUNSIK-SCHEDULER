import 'dart:convert';
import 'package:crypto/crypto.dart';

String payloadHash(String text) => sha256.convert(utf8.encode(text)).toString();

List<String> splitPayload(String text, {int maxBytes = 80000}) {
  if (maxBytes < 4) throw ArgumentError.value(maxBytes);
  final chunks = <String>[];
  var buffer = StringBuffer();
  var size = 0;
  for (final rune in text.runes) {
    final length = rune <= 0x7f
        ? 1
        : rune <= 0x7ff
        ? 2
        : rune <= 0xffff
        ? 3
        : 4;
    if (size + length > maxBytes && size > 0) {
      chunks.add(buffer.toString());
      buffer = StringBuffer();
      size = 0;
    }
    buffer.writeCharCode(rune);
    size += length;
  }
  if (size > 0 || chunks.isEmpty) chunks.add(buffer.toString());
  return chunks;
}

Map<String, dynamic> decodePayload(List<String> chunks, String expectedHash) {
  final text = chunks.join();
  if (payloadHash(text) != expectedHash) {
    throw const FormatException('원문 조각의 무결성을 확인할 수 없습니다.');
  }
  return Map<String, dynamic>.from(jsonDecode(text) as Map);
}
