// 1.50 (A1-03·a): _describeErrorVisible reusa el memo de
// conectividad (_enLineaParaFoto) en vez de pagar un
// lookup DNS fresco por error.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A1-03·a · la descripción de error usa el memo', () {
    final src = File('lib/sync.dart').readAsStringSync();
    final i = src.indexOf('Future<ErrorSync> _describeErrorVisible');
    final bloque = src.substring(i, i + 1600);
    expect(bloque.contains('(await _enLineaParaFoto()) == true'),
        isTrue);
    expect(bloque.contains('await _hayInternet()'), isFalse,
        reason: 'sin lookup fresco dentro de _describeErrorVisible');
  });
}
