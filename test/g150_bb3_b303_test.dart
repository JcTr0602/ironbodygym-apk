// 1.50 B3-03: la tercera columna del resumen de Pago no
// pinta el método que está en cero.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Efectivo y Transferencia se pintan solo con importe > 0', () {
    final s = File('lib/ui/pago.dart').readAsStringSync();
    final i = s.indexOf('Widget _resumenDia()');
    final tramo = s.substring(i, s.indexOf('Widget _ultimosCobros()', i));
    expect(tramo, contains('if (_efectivoHoy > 0) ...['));
    expect(tramo, contains('if (_transferHoy > 0) ...['));
  });
}
