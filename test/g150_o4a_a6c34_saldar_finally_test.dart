// 1.50 · A6c-34 — _saldar captura también la excepción
// genérica de encolarSaldarFiado y libera _saldando en
// finally: ninguna venta queda incobrable por un fallo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/cuentas_por_cobrar.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _saldar');
  final f = src.substring(ini, src.indexOf('Widget build', ini));

  test('hay catch genérico con aviso y finally que libera', () {
    expect(f, contains("AppLog.error('fiados', 'saldar_fallo'"));
    expect(f, contains('} finally {'));
    expect(f, contains('_saldando.remove(ventaId));'));
  });
}
