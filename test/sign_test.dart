import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sesame_unlock/sesame_api.dart';

Uint8List _hex(String s) {
  final out = Uint8List(s.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(s.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String _hexOf(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  test('SESAME 署名ベクタ（secret 0123…cdef / ts 1700000000）', () {
    expect(
      sesameSign('0123456789abcdef0123456789abcdef', 1700000000),
      'c1079d47ac8cf9875a7cc2afd44141bf',
    );
  });

  test('RFC 4493 AES-CMAC ベクタ', () {
    final key = _hex('2b7e151628aed2a6abf7158809cf4f3c');
    expect(
      _hexOf(cmac(key, const [])),
      'bb1d6929e95937287fa37d129b756746',
    );
    expect(
      _hexOf(cmac(key, _hex('6bc1bee22e409f96e93d7e117393172a'))),
      '070a16b46b4d4144f79bdd9dd04a287c',
    );
    expect(
      _hexOf(cmac(key, _hex(
        '6bc1bee22e409f96e93d7e117393172a'
        'ae2d8a571e03ac9c9eb76fac45af8e51'
        '30c81c46a35ce411',
      ))),
      'dfa66747de9ae63030ca32611497c827',
    );
    expect(
      _hexOf(cmac(key, _hex(
        '6bc1bee22e409f96e93d7e117393172a'
        'ae2d8a571e03ac9c9eb76fac45af8e51'
        '30c81c46a35ce411e5fbc1191a0a52ef'
        'f69f2445df4f9b17ad2b417be66c3710',
      ))),
      '51f0bebf7e3b9d92fc49741779363cfe',
    );
  });

  test('署名は32桁hexで、LE32の[1:4]だけを使う（256秒で変化）', () {
    final secret = '0123456789abcdef0123456789abcdef';
    final a = sesameSign(secret, 1700000000);
    expect(a, matches(RegExp(r'^[0-9a-f]{32}$')));
    // 下位1バイトは捨てるので、1秒差では署名は変わらない。
    expect(sesameSign(secret, 1700000001), a);
    // 3バイト目（256秒）が変われば署名も変わる。
    expect(sesameSign(secret, 1700000256), isNot(a));
  });
}
