// 1.50 B3-01: «Últimos cobros» va tras la lista de clientes
// en el build de PagoScreen (su ExpansionTile ya no aplasta
// la tarea de cobrar al desplegarse).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el build pinta la lista (Expanded) antes que _ultimosCobros', () {
    final s = File('lib/ui/pago.dart').readAsStringSync();
    final build = s.substring(s.indexOf('Widget build(BuildContext context)'));
    final iLista = build.indexOf('Expanded(');
    final iUltimos = build.indexOf('_ultimosCobros(),');
    expect(iLista, greaterThan(0));
    expect(iUltimos, greaterThan(iLista));
  });
}
