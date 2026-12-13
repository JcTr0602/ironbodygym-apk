// 1.50 B2b-06: bandera de inicialización de meses (ya
// viva de A6b-18) y pie ancho de 48 dp «Ver historial
// completo».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha_secciones.dart').readAsStringSync();

  test('cerrar el último mes no lo reabre: bandera, no conjunto vacío', () {
    expect(s, contains('bool _mesesInicializados = false;'));
    expect(s, contains('if (!_mesesInicializados && grupos.isNotEmpty)'));
    expect(s,
        isNot(contains('_mesesAbiertos.isEmpty && grupos.isNotEmpty')));
  });

  test('pie ancho de 48 dp con el rótulo verdadero', () {
    expect(s, contains("label: const Text('Ver historial completo')"));
    expect(s, isNot(contains("Text('Ver pagos anteriores')")));
    final i = s.indexOf('Ver historial completo');
    expect(s.substring(i - 400, i), contains('height: 48,'));
  });
}
