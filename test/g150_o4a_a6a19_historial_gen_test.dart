// 1.50 · A6a-19 — _verHistorialCompleto captura el fallo (lo
// anuncia y lo registra) y descarta su resultado si una recarga
// más nueva ya ganó (chequeo de _cargaGen).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _verHistorialCompleto');
  final flujo = src.substring(ini, src.indexOf('_refrescarFicha', ini));

  test('captura la generación al entrar y la valida antes de pintar', () {
    expect(flujo, contains('final genAlEntrar = _cargaGen;'));
    expect(flujo, contains('genAlEntrar != _cargaGen'));
  });

  test('el fallo se anuncia y se registra, no queda mudo', () {
    expect(flujo, contains('} catch (e) {'));
    expect(flujo, contains("AppLog.error('ficha historial completo', '\$e')"));
    expect(flujo, contains('No se pudo cargar el historial completo'));
  });
}
