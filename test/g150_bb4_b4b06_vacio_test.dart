/// 1.50 (B4b-06) — test de criterio: el vacío «Sin
/// resultados» de Pagaron lleva su acción de limpiar.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pagaron_mes: vacío con acción de limpiar búsqueda', () {
    final s = File('lib/ui/pagaron_mes.dart').readAsStringSync();
    final i = s.indexOf("titulo: 'Sin resultados'");
    final bloque = s.substring(i, i + 600);
    expect(bloque.contains("textoAccion: 'Limpiar búsqueda'"), isTrue);
    expect(bloque.contains('onAccion:'), isTrue);
  });
}
