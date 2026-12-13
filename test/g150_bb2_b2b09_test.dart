// 1.50 B2b-09: ancla de teléfono distinguible por su icono
// de acción y botón de foto grafitoTactico también en oscuro.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha_secciones.dart').readAsStringSync();

  test('el icono del ancla sale de telefonoEsWa', () {
    expect(
        s, contains("telefonoEsWa ? Icons.chat_rounded : Icons.call_rounded"));
    expect(s, contains('child: conIcono,'));
  });

  test('foto en oscuro: grafitoTactico, no superficie', () {
    final i = s.indexOf('Widget _botonFoto');
    final tramo = s.substring(i, i + 1800);
    expect(tramo, contains('? AppColores.grafitoTactico'));
    expect(tramo, isNot(contains('? AppColores.superficie(context)')));
    // El suelo táctil de 48×48 queda intacto.
    expect(tramo, contains('width: 48,'));
    expect(tramo, contains('height: 48,'));
  });
}
