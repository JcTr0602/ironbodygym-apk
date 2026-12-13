// 1.50 B1b-04: el héroe del Panel es grafito plano sin sombra.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('B1b-04: _tarjetaHeroe sin gradiente ni BoxShadow', () {
    final s = File('lib/ui/dashboard.dart').readAsStringSync();
    final ini = s.indexOf('Widget _tarjetaHeroe()');
    final fin = s.indexOf('Widget _heroeCifra', ini);
    final heroe = s.substring(ini, fin);
    expect(heroe, isNot(contains('gradienteNaranja')));
    expect(heroe, isNot(contains('BoxShadow')));
    expect(heroe, contains('AppColores.grafitoTactico'));
    expect(heroe, contains('AppRadio.lg'));
  });
}
