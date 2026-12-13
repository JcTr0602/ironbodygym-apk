// 1.50 B2a-01: Información plegable cerrada por defecto,
// aviso de conciliación FUERA de la tarjeta y fila de
// notas accionable conservada fuera del pliegue.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha.dart').readAsStringSync();

  test('Información es _TarjetaPlegableFicha con su resumen de estado', () {
    expect(s, contains("'ficha-plegable-info'"));
    expect(s, contains("titulo: 'Información del cliente',"));
    expect(s, contains('resumen: textoEstadoLlanoFicha('));
  });

  test('el aviso de conciliación va ANTES de la tarjeta, no dentro', () {
    final iAviso = s.indexOf("'Comprobar ahora'");
    final iTarjeta = s.indexOf("'ficha-plegable-info'");
    expect(iAviso, lessThan(iTarjeta));
  });

  test('la fila de notas queda FUERA del pliegue (tras su cierre)', () {
    final iTarjeta = s.indexOf("'ficha-plegable-info'");
    final iNotas = s.indexOf('// (d) Notas — 1.50 (B2a-09)', iTarjeta);
    expect(iNotas, greaterThan(iTarjeta));
    // Entre la tarjeta y las notas está el cierre del hijo.
    final tramo = s.substring(iTarjeta, iNotas);
    expect(tramo, contains('FilaInfoFicha('));
  });
}
