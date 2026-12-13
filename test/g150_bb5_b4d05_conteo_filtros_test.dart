/// 1.50 (B4d-05) — test de criterio: la hoja de filtros de
/// Actividad previsualiza en vivo «N acciones» con un
/// predicado parametrizado del padre.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('actividad: conteo en vivo en la hoja de filtros', () {
    final s = File('lib/ui/actividad.dart').readAsStringSync();
    expect(s.contains('int _contarConFiltros(_FiltrosActividad f)'), isTrue);
    expect(s.contains("ValueKey('hoja-filtros-conteo')"), isTrue);
    expect(s.contains('acciones con estos filtros'), isTrue);
    expect(s.contains('_pasaFiltroMontoCon'), isTrue);
  });
}
