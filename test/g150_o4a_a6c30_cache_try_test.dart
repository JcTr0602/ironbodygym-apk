// 1.50 · A6c-30 — leerCache va en su propio try/catch con
// log: un fallo de disco al leer la foto no bloquea la
// consulta fresca de Actividad.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/actividad_cliente.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _pintarCacheYConsultar');
  final f = src.substring(ini, src.indexOf('Widget _botonReintentar', ini));

  test('la caché se lee protegida y la consulta sigue siempre', () {
    expect(f, contains('try {'));
    expect(f, contains("AppLog.error('actividad', 'leer_cache_fallo'"));
    expect(f, contains('await _consultar(gen);'));
  });
}
