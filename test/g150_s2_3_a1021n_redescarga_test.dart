// 1.50 S2-3 (A10-21·n): la re-descarga del espejo queda
// bloqueada por defecto mientras haya _errorCarga (aunque
// el último 0 verificado siga en pie), con Reintentar
// destacado; la salida forzada es confirmación separada.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/panel_resto_sistema.dart';

void main() {
  test('puerta segura: 0 con error no basta', () {
    expect(
        puedeRedescargarEspejoSeguro(pendientes: 0, errorCarga: false),
        isTrue);
    expect(
        puedeRedescargarEspejoSeguro(pendientes: 0, errorCarga: true),
        isFalse);
    expect(
        puedeRedescargarEspejoSeguro(pendientes: 3, errorCarga: false),
        isFalse);
  });

  test('A10-21·n · salida forzada separada presente', () {
    final src = File('lib/ui/panel_resto_sistema.dart').readAsStringSync();
    expect(src.contains('Re-descargar SIN comprobar la cola'), isTrue);
    expect(src.contains('f5_redescargar_espejo_forzada'), isTrue);
  });
}
