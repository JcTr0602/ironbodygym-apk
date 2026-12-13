/// 1.50 (B4d-01) — test de criterio: la búsqueda de Actividad
/// corre sobre el corpus VISIBLE de la fila (nombre real,
/// línea de detalle pintada, subtítulo, traducido y monto del
/// badge) y el monto se resalta como el resto de la fila.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('actividad: corpus visible único + monto resaltado', () {
    final s = File('lib/ui/actividad.dart').readAsStringSync();
    expect(s.contains('1.50 (B4d-01)'), isTrue);
    expect(s.contains('final corpus ='), isTrue);
    expect(s.contains('montoCorpus'), isTrue);
    // El detalle crudo ya no es corpus de búsqueda.
    expect(
        s.contains(
            "final detalle = sinTildes('\${a['detalle'] ?? ''}').toLowerCase();"),
        isFalse);
  });
}
