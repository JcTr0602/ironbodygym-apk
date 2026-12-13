/// 1.50 (B4d-03) — test de criterio: hint dinámico según el
/// recorte del feed y aviso de alcance en hueco fijo en ambas
/// cabeceras (completa y embebida).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('actividad: hint dinámico + hueco fijo de alcance', () {
    final s = File('lib/ui/actividad.dart').readAsStringSync();
    expect(s.contains('Buscar en las últimas 500 acciones…'), isTrue);
    expect(s.contains("ValueKey('actividad-aviso-alcance')"), isTrue);
    expect('_avisoAlcanceBusqueda()'.allMatches(s).length,
        greaterThanOrEqualTo(3));
  });
}
