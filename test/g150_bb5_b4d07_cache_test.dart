/// 1.50 (B4d-07) — test de criterio: la caché ilegible tiene
/// rama propia con su título y «Todo al día» del entrenador
/// ya no ofrece la acción muerta de sincronizar.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('actividad: rama de caché ilegible + Todo al día sin acción', () {
    final s = File('lib/ui/actividad.dart').readAsStringSync();
    expect(s.contains('No se pudo leer la actividad guardada'), isTrue);
    expect(s.contains('1.50 (B4d-07)'), isTrue);
    final i = s.indexOf("titulo: 'Todo al día'");
    final tramo = s.substring(i - 200, i + 300);
    expect(tramo.contains("textoAccion: 'Sincronizar'"), isFalse);
  });
}
