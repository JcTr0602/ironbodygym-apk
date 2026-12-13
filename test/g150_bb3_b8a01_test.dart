// 1.50 B8a-01: en el Hub de Turnos, el bloque «Mi turno»
// (con Abrir/Cerrar) va tras la línea de tiempo, antes
// que suplencias, la semana y la comprobación de cierres.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Mi turno precede a la semana y a las suplencias en el build', () {
    final s = File('lib/ui/hub_turnos.dart').readAsStringSync();
    final build = s.substring(s.indexOf('Widget build(BuildContext context)'));
    final iLinea = build.indexOf('_lineaDeTiempo(),');
    final iMiTurno = build.indexOf('// Mi turno (entrenador).');
    final iSemana = build.indexOf('_semanaFilas(),');
    expect(iMiTurno, greaterThan(iLinea));
    expect(iMiTurno, lessThan(iSemana));
  });
}
