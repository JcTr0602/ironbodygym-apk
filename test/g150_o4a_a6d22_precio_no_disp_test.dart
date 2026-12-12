// 1.50 · A6d-22 — PrecioNoDisponible se captura en
// _guardar con mensaje y log, y _resumenEnVivo atiende
// snap.hasError en vez de pintar precios de referencia.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/inscribir.dart').readAsStringSync();

  test('_guardar captura PrecioNoDisponible con log y aviso', () {
    expect(src, contains('} on PrecioNoDisponible catch (e) {'));
    expect(src, contains("AppLog.error('inscribir', 'precio_no_disponible'"));
  });

  test('el resumen en vivo muestra el error de precios', () {
    final ini = src.indexOf('Widget _resumenEnVivo()');
    final f = src.substring(ini, ini + 3200);
    expect(f, contains('if (snap.hasError) {'));
    expect(f, contains('Precios no disponibles'));
  });
}
