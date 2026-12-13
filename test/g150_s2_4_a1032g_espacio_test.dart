// 1.50 S2-4 (A10-32·g): «Ver espacio» pasa por _conOperacionDatos
// y un cálculo incompleto se presenta como total parcial.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-32·g · completitud del tamaño y total parcial', () {
    final src = File('lib/ui/ajustes.dart').readAsStringSync();
    expect(src.contains('({int bytes, bool completo})> _tamanoDir'), isTrue);
    expect(src.contains('Total parcial:'), isTrue);
    expect(src.contains('(cálculo incompleto)'), isTrue);
    expect(src.contains("_conOperacionDatos('espacio', _verEspacio)"), isTrue);
  });
}
