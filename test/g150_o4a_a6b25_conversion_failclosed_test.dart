// 1.50 · A6b-25 — _cargarConversionPendiente es fail-closed:
// si la lectura falla, la conversión queda «no verificada»,
// se registra el error y la UI bloquea Generar PIN con
// reintento (antes: catch mudo y PIN ofrecido).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha_acceso_app.dart').readAsStringSync();

  test('el fallo marca no-verificada y queda en bitácora', () {
    expect(src, contains('bool _conversionNoVerificada = false;'));
    expect(src, contains("AppLog.error('ficha acceso conversión pendiente'"));
    expect(src, contains('_conversionNoVerificada = true)'));
  });

  test('la UI bloquea el PIN en la rama no verificada', () {
    final ini = src.indexOf('acceso == null && _conversionNoVerificada');
    final f = src.substring(ini, ini + 1200);
    expect(f, contains('Por seguridad no se '));
    expect(f, contains('Reintentar'));
    expect(f, isNot(contains('Generar PIN para App')));
  });
}
