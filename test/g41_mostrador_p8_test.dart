/// 1.41 · G41-MOSTRADOR pieza 8 (pedido de Jc,
/// 2026-11-30): «Pagaron el mes» CLARO también en la
/// vista principal del entrenador — para él esa
/// cifra es su medidor de nómina (cobra por cliente
/// que paga). La banda del dueño ya lo enseñaba como
/// fila con su %; la del entrenador lo tenía como una
/// celda más de la rejilla, sin % y sin protagonismo.
///
/// Contrato de fuente: la fila protagonista existe
/// (número grande + % de activos + puerta a la
/// lista), la celda vieja de la rejilla murió y la
/// celda «Mi base del mes» conserva su literal y su
/// permiso (M1-07/H-08 intactos).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('contrato de fuente: «Pagaron el mes» '
      'protagonista en la banda del entrenador', () {
    final home = File('lib/ui/home.dart').readAsStringSync();
    final i = home.indexOf('Widget _bandaTurno()');
    final j = home.indexOf('Widget _filaPagaronMesEntrenador()');
    expect(i, greaterThanOrEqualTo(0));
    expect(j, greaterThan(i),
        reason: 'la fila protagonista existe tras la '
            'banda del entrenador');
    final banda = home.substring(i, j);
    expect(banda, contains('_filaPagaronMesEntrenador()'),
        reason: 'la banda monta la fila protagonista');
    expect(banda, isNot(contains("'Pagaron el mes'")),
        reason: 'la celda vieja de la rejilla murió: '
            'el rótulo ya solo vive en la fila '
            'protagonista');
    expect(banda, contains("'Mi base del mes (×\$_tarifaMes)'"),
        reason: 'la base conserva su literal (H-08) y '
            'su compuerta de permiso (M1-07)');
    final fila = home.substring(j, home.indexOf('/// La clave de la bandeja', j));
    expect(fila, contains('PagaronMesScreen'),
        reason: 'la fila entera es la puerta a la '
            'lista, como en la banda del dueño');
    expect(fila, contains('% de'),
        reason: 'la fila dice su % de activos');
    expect(fila, contains("ValueKey('hoy-pagaron-mes')"));
  });
}
