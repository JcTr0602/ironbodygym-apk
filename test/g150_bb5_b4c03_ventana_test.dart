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
    // 1.54 Diferencial (a) P-03: la sección se ordena (dinero
    // primero) antes de cortar: la ventana de 12 vive sobre
    // fallidasOrdenadas, no sobre _fallidas en crudo.
    expect(s.contains('fallidasOrdenadas.take(12)'), isTrue);
    expect(s.contains("ValueKey('cola-fallidas-ver-todas')"), isTrue);
  });
}
