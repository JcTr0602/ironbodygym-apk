// 1.50 B1b-10: héroe de Mi Día a la izquierda; avisos fuera del héroe.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('héroe alineado a la izquierda, color intacto, aviso propio', () {
    final s = File('lib/ui/mi_dia.dart').readAsStringSync();
    final ini = s.indexOf('List<Widget> _seccionHeroeHoy');
    final heroe = s.substring(ini, s.indexOf('List<Widget> _seccionAvisoHeroeHoy', ini));
    expect(heroe, contains('crossAxisAlignment: CrossAxisAlignment.start'));
    expect(heroe, contains('color: AppColores.naranja'));
    expect(heroe, isNot(contains('_sumaIncompleta')));
    expect(heroe, isNot(contains('aún sin reflejar')));
    final aviso = s.substring(s.indexOf('List<Widget> _seccionAvisoHeroeHoy'),
        s.indexOf('List<Widget> _seccionAvisoTurnosHoy'));
    expect(aviso, contains('_sumaIncompleta'));
    expect(aviso, contains('aún sin reflejar'));
  });
}
