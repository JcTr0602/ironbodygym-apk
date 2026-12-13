// 1.50 B1a-06: tira de salud con asuntos reales y líneas;
// frescura solo cede ante el aviso de antigüedad.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/home.dart').readAsStringSync();

  test('la tira admite 2 líneas (3 en fallo) y nombra los asuntos', () {
    expect(s, contains('int lineas = 2'));
    expect(s, contains('maxLines: lineas'));
    expect(s, contains('lineas: esFallo ? 3 : 2'));
    expect(s, contains("problemas.map((p) => p.texto).join(' · ')"));
    final slot = s.substring(s.indexOf('Widget _slotSalud()'),
        s.indexOf('Widget _filaDetalleSalud', s.indexOf('Widget _slotSalud()')));
    expect(slot, isNot(contains('· +')), reason: 'fuera el «+N más»');
    expect(slot, isNot(contains('problemas.length - 1')));
  });

  test('la frescura solo se oculta con el aviso de antigüedad', () {
    final ini = s.indexOf('bool get _saludEsSync');
    final g = s.substring(ini, ini + 500);
    expect(g, contains("p.first.id == 'sync-aviso'"));
    expect(g, isNot(contains("'sync-fallo'")));
  });
}
