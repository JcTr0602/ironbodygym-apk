// 1.50 A7e-16: roles *Texto solo en textos; iconos/bordes brillantes.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('los textos de error de transversales usan errorTexto', () {
    final s = File('lib/ui/transversales.dart').readAsStringSync();
    // Tres textos: rótulo de zona de riesgo, línea de error
    // y estado de error.
    expect('errorTexto(context)'.allMatches(s).length,
        greaterThanOrEqualTo(3));
    // Ningún Text pinta ya con el error brillante crudo.
    expect(s, isNot(contains('.copyWith(color: AppColores.error)')));
  });
  test('icono y borde de la zona de riesgo conservan el brillante', () {
    final s = File('lib/ui/transversales.dart').readAsStringSync();
    expect(s, contains('size: 18, color: AppColores.error)'));
    expect(s, contains('colorBorde: AppColores.error'));
  });
}
