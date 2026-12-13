// 1.50 (A4A-30): el no_legible transitorio no se
// persiste como motivoNoLigera ni descarta el parche
// por SHA al aplicar; se reevalúa con enfriamiento.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A4A-30 · no_legible transitorio sin persistir', () {
    final src =
        File('lib/actualizador_controlador.dart').readAsStringSync();
    expect(src.contains('_noLegibleTransitorio'), isTrue);
    final i = src.indexOf('if (motivo == MotivoDelta.noLegible) {');
    final fin = src.indexOf('if (motivo != null) {', i);
    final bloque = src.substring(i, fin);
    expect(bloque.contains('motivoNoLigera'), isFalse,
        reason: 'la rama transitoria no persiste el motivo');
    expect(bloque.contains('guardarEstado'), isFalse,
        reason: 'la rama transitoria no escribe estado');
    expect(bloque.contains('return (estado: estado, parche: false);'),
        isTrue);
  });
}
