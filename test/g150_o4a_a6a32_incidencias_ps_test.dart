// 1.50 · A6a-32 — TarjetaIncidenciasFicha respalda su
// expansión en PageStorage, claveada por id de incidencia:
// reciclar la fila ya no la colapsa.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();
  final ini = src.indexOf('class _TarjetaIncidenciasFichaState');
  final f = src.substring(ini, src.indexOf('class FichaScreen', ini));

  test('la expansión se clavea por id y se respalda en PageStorage', () {
    expect(f, contains("identifier: 'tarjeta-incidencias-ficha'"));
    expect(f, contains('readState(context'));
    expect(f, contains('writeState(context'));
    expect(f, contains("inc['id'] ?? 'idx\$k'"));
    expect(f, isNot(contains('final Set<int> _expandidas')));
  });
}
