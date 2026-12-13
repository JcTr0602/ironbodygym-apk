// 1.50 B3-09: con entrada directa de meses en el selector
// de Período, el segundo selector «Meses:» no se pinta
// (dos controles para la misma variable).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el selector Meses se oculta cuando _periodoDirecto', () {
    final s = File('lib/ui/dialogo_pago.dart').readAsStringSync();
    final i = s.indexOf("const Text('Meses:')");
    final tramo = s.substring(i - 700, i);
    expect(tramo, contains('!_periodoDirecto'));
    expect(tramo, contains("tipoSel.id == 'mensual'"));
  });
}
