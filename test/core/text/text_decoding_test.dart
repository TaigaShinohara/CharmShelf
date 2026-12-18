import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/text/cp932_table.g.dart';
import 'package:private_shelf/core/text/text_decoding.dart';

/// 「髙橋さんの①メモ～ｶﾅ\r\n第二行」を Python の cp932 で符号化したもの。
const _shiftJisSample = [
  238, 224, 139, 180, 130, 179, 130, 241, 130, 204, 135, 64, 131, 129, //
  131, 130, 129, 96, 182, 197, 13, 10, 145, 230, 147, 241, 141, 115,
];
const _shiftJisText = '髙橋さんの①メモ～ｶﾅ\r\n第二行';

void main() {
  group('decodeTextBytes', () {
    test('UTF-8はそのまま読む', () {
      expect(decodeTextBytes(utf8.encode('こんにちは')), 'こんにちは');
    });

    test('UTF-8のBOMは本文に含めない', () {
      expect(decodeTextBytes([0xEF, 0xBB, 0xBF, ...utf8.encode('本文')]), '本文');
    });

    test('BOM付きUTF-16（LE/BE）を文字化けさせずに読む', () {
      const text = '日本語のメモ😀';
      final units = text.codeUnits;
      final le = [
        0xFF,
        0xFE,
        for (final u in units) ...[u & 0xFF, u >> 8],
      ];
      final be = [
        0xFE,
        0xFF,
        for (final u in units) ...[u >> 8, u & 0xFF],
      ];
      expect(decodeTextBytes(le), text);
      expect(decodeTextBytes(be), text);
    });

    test('Shift_JIS（CP932）のテキストを文字化けさせずに読む', () {
      expect(decodeTextBytes(_shiftJisSample), _shiftJisText);
    });

    test('壊れたUTF-8は、Shift_JISとして読めなければUTF-8のまま置換文字にする', () {
      expect(decodeTextBytes([0x41, 0xFF, 0x42]), 'A\uFFFDB');
    });

    test('末尾で切れたUTF-8をShift_JISと取り違えない', () {
      final bytes = utf8.encode('これは日本語の文章です。');
      final truncated = bytes.sublist(0, bytes.length - 1);
      expect(decodeTextBytes(truncated), startsWith('これは日本語の文章です'));
    });
  });

  group('decodeShiftJis', () {
    test('表は先頭バイト60種×後続バイト188種ぶんある', () {
      expect(cp932DoubleByteTable.length, 60 * 188);
    });

    test('読めない並びは置換文字にして数え、後続のASCIIは読み直す', () {
      // 0x81 0x20: 2バイト目がASCIIなので、空白は次の文字として残る。
      // 0xFF: Shift_JISにない1バイト。末尾の0x82は2バイト目がない。
      final result = decodeShiftJis([0x81, 0x20, 0x41, 0xFF, 0x82]);
      expect(result.text, '\uFFFD A\uFFFD\uFFFD');
      expect(result.invalidCount, 3);
    });

    test('IBM拡張文字（0xFA〜0xFC）も読む', () {
      expect(decodeShiftJis([0xFB, 0xFC]).text, '髙');
    });
  });
}
