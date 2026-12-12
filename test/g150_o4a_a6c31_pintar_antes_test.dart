// 1.50 · A6c-31 — _consultar pinta los datos frescos ANTES
// de guardar la caché, y guardarCache va en su propio try:
// su fallo ya no rotula «sin conexión» con datos buenos.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/actividad_cliente.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _consultar');
  final f = src.substring(ini, src.indexOf('Future<void> _cambiarRango', ini));

  test('el setState de datos precede a guardarCache, que va protegido',
      () {
    final iPintar = f.indexOf('_filas = filas;');
    final iGuardar = f.indexOf('await _servicio.guardarCache');
    expect(iPintar, greaterThanOrEqualTo(0));
    expect(iGuardar, greaterThan(iPintar));
    expect(f, contains("AppLog.error('actividad', 'guardar_cache_fallo'"));
  });
}
