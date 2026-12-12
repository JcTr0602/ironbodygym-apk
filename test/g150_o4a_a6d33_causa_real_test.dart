// 1.50 · A6d-33 — El catch de _cargar en Planes pendientes
// registra la causa y la enseña (mensajeErrorPlanesIa),
// manteniendo la pista de conexión: fuera el catch mudo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/planes_pendientes.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _cargar()');
  final f = src.substring(ini, src.indexOf('Future<void> _abrirReal', ini));

  test('el fallo de carga se registra y guarda su causa', () {
    expect(f, contains("AppLog.error('planes', 'cargar_fallo'"));
    expect(f, contains('_errorCausa = mensajeErrorPlanesIa(e);'));
    expect(f, isNot(contains('catch (_) {')));
    expect(src, contains('if (_errorCausa != null) ...['));
  });
}
