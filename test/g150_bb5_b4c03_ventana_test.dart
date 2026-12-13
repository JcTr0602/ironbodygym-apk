/// 1.50 (B4c-03) — test de criterio: «Operaciones recientes»
/// lleva conteo y «Qué falló» limita las ops a 12 con botón
/// ancho «Ver las restantes» (patrón de las fotos).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cola: conteo en recientes + ventana de 12 en Qué falló', () {
    final s = File('lib/ui/cola.dart').readAsStringSync();
    expect(s.contains('Operaciones recientes ·'), isTrue);
    expect(s.contains('_fallidas.take(12)'), isTrue);
    expect(s.contains("ValueKey('cola-fallidas-ver-todas')"), isTrue);
  });
}
