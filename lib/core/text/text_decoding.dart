import 'dart:convert';

import 'cp932_table.g.dart';

/// テキストファイルのバイト列を文字列にする。
///
/// 先頭のBOMでUTF-16（LE/BE）とUTF-8を見分ける（BOMは本文に含めない）。
/// BOMがなければUTF-8として読み、UTF-8として正しくない並びがあるときは
/// Shift_JIS（Windowsの日本語、CP932）でも読んでみて、壊れた文字が少ない方を
/// 使う。どちらでも読めない並びは置換文字（U+FFFD）にして、読み込みは
/// 止めない。
String decodeTextBytes(List<int> bytes) {
  if (bytes.length >= 2) {
    final isLittleEndian = bytes[0] == 0xFF && bytes[1] == 0xFE;
    final isBigEndian = bytes[0] == 0xFE && bytes[1] == 0xFF;
    if (isLittleEndian || isBigEndian) {
      final units = List<int>.generate((bytes.length - 2) ~/ 2, (i) {
        final a = bytes[2 + i * 2];
        final b = bytes[3 + i * 2];
        return isLittleEndian ? a | (b << 8) : (a << 8) | b;
      });
      return String.fromCharCodes(units);
    }
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    final asUtf8 = utf8.decode(bytes, allowMalformed: true);
    final asShiftJis = decodeShiftJis(bytes);
    return asShiftJis.invalidCount < _replacementCount(asUtf8)
        ? asShiftJis.text
        : asUtf8;
  }
}

/// Shift_JIS（CP932）の [bytes] を文字列にし、読めなかった箇所の数も返す。
///
/// 読めない並びは置換文字にする。2バイト文字の2バイト目がASCIIのときは、
/// そのASCIIを次の文字として読み直す（WHATWG Encoding Standard と同じ扱い）。
({String text, int invalidCount}) decodeShiftJis(List<int> bytes) {
  final buffer = StringBuffer();
  var invalid = 0;
  var i = 0;
  while (i < bytes.length) {
    final lead = bytes[i];
    if (lead <= 0x80) {
      buffer.writeCharCode(lead);
      i++;
      continue;
    }
    if (lead >= 0xA1 && lead <= 0xDF) {
      // 半角カナ
      buffer.writeCharCode(0xFF61 + lead - 0xA1);
      i++;
      continue;
    }
    final leadIndex = lead <= 0x9F
        ? lead - 0x81
        : (lead >= 0xE0 && lead <= 0xFC ? lead - 0xE0 + 31 : -1);
    if (leadIndex < 0) {
      buffer.writeCharCode(0xFFFD);
      invalid++;
      i++;
      continue;
    }
    final trail = i + 1 < bytes.length ? bytes[i + 1] : -1;
    final trailIndex = trail >= 0x40 && trail <= 0x7E
        ? trail - 0x40
        : (trail >= 0x80 && trail <= 0xFC ? trail - 0x41 : -1);
    final char = trailIndex < 0
        ? 0xFFFD
        : cp932DoubleByteTable.codeUnitAt(leadIndex * 188 + trailIndex);
    if (char == 0xFFFD) {
      buffer.writeCharCode(0xFFFD);
      invalid++;
      // 2バイト目がASCIIなら、それは次の文字として読む。
      i += trail >= 0 && trail < 0x80 ? 1 : 2;
      if (trail < 0) i = bytes.length;
      continue;
    }
    buffer.writeCharCode(char);
    i += 2;
  }
  return (text: buffer.toString(), invalidCount: invalid);
}

int _replacementCount(String text) {
  var count = 0;
  for (final unit in text.codeUnits) {
    if (unit == 0xFFFD) count++;
  }
  return count;
}
