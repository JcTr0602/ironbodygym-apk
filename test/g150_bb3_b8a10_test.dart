// 1.50 B8a-10: la ranura de franja del Hub tiene un solo
// destino (la hoja del día) para dueño y entrenador; la
// suplencia sigue viva dentro de la hoja del día. La
// retirada de _filaFranja NO se hace (la deja la nota a
// captura).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la ranura abre siempre el detalle del día', () {
    final s = File('lib/ui/hub_turnos.dart').readAsStringSync();
    final i = s.indexOf('Widget _ranuraFranja(');
    final tramo = s.substring(i, s.indexOf('Widget _filaFranja', i) > i
        ? s.indexOf('Widget _filaFranja', i)
        : i + 2500);
    expect(tramo, contains('onTap: () => _abrirDetalleDia(dia),'));
    expect(tramo, isNot(contains('abreSuplencia')));
    // La suplencia sigue accesible desde la hoja del día.
    expect(s, contains('await _marcarSuplencia(dia, suplenciables);'));
  });
}
