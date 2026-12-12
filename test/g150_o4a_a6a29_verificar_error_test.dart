// 1.50 · A6a-29 — _verificarServidor: tras _cargar(), si la
// ficha quedó en error (_errorCargaFicha) no se anuncia
// «Datos al día con el servidor».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _verificarServidor');
  final f = src.substring(ini, src.indexOf('etiquetasCampo', ini));

  test('el chequeo de _errorCargaFicha va tras _cargar y antes de comparar',
      () {
    final iCargar = f.indexOf('await _cargar();');
    final iError = f.indexOf('if (_errorCargaFicha) {');
    expect(iCargar, greaterThanOrEqualTo(0));
    expect(iError, greaterThan(iCargar));
    expect(f, contains('no se pudo recargar'));
  });
}
