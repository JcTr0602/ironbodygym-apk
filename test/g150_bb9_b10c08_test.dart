// 1.50 (B10c-08, CONFIRMADA) — los avisos del dueño al
// arrancar se presentan en UN solo diálogo (antes, un
// DialogoApp «Entendido» por aviso, en bucle), con la
// semántica de «visto» intacta: una_vez se marca antes
// de mostrar y descartable después de cerrar.
// Test de fuente (patrón BB-1, métodos privados de
// Home).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/home.dart').readAsStringSync();
  final ini = s.indexOf('Future<void> _mostrarAvisosDueno()');
  final fn = s.substring(ini, s.indexOf('@override', ini));

  test('B10c-08: un solo showDialog para todos los avisos', () {
    // (La otra mención a «showDialog» en la función es
    // el comentario de M1-08, no una llamada.)
    expect('await showDialog'.allMatches(fn).length, 1);
    expect(fn, contains("avisos.length == 1 ? avisos.single.titulo : 'Avisos'"));
  });

  test('B10c-08: la semántica de visto se conserva por modo', () {
    final iUnaVez = fn.indexOf("aviso.modo == 'una_vez'");
    final iDialogo = fn.indexOf('await showDialog');
    final iDescartable = fn.indexOf("aviso.modo == 'descartable'");
    expect(iUnaVez, greaterThanOrEqualTo(0));
    expect(iDescartable, greaterThanOrEqualTo(0));
    expect(iUnaVez, lessThan(iDialogo),
        reason: 'una_vez se marca ANTES de mostrar');
    expect(iDescartable, greaterThan(iDialogo),
        reason: 'descartable se marca DESPUÉS de cerrar');
    expect(fn, contains('marcarVisto(aviso, descartado: true)'));
  });
}
