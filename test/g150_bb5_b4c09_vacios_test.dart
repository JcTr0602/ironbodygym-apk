/// 1.50 (B4c-09) — test de criterio: los vacíos de la Cola y
/// del DetalleSync traen siguiente paso; el caso «todo en
/// Qué falló» usa la jerarquía de vacío de la casa y el
/// placeholder del detalle distingue tipo y recarga.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cola/detalle: vacíos con siguiente paso', () {
    final s = File('lib/ui/cola.dart').readAsStringSync();
    expect(s.contains("textoAccion: 'Sincronizar ahora'"), isTrue);
    // 1.54 Diferencial (a) P-03: el vacío nombra la sección
    // nueva, «Requiere atención».
    expect(s.contains('Todo está en «Requiere atención»'), isTrue);
    expect(s.contains("ValueKey('detalle-sync-vacio-recargar')"), isTrue);
    expect(s.contains("_placeholder(tipo: 'tablas bajadas')"), isTrue);
  });
}
