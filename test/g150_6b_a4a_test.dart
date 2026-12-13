/// Gestión 1.50 · Oleada 6B — huecos A4A del actualizador.
///
/// Contratos de fuente sobre lib/actualizador_*.dart, con el
/// criterio de la línea: el actualizador se ejerce en el
/// banco real al cierre de la versión; aquí se fija el
/// sitio, el orden y la forma de cada corrección.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final controlador =
      File('lib/actualizador_controlador.dart').readAsStringSync();

  group('A4A-16 · descartar no cancela la vía nativa dos veces',
      () {
    test('en descartar() la cancelación nativa llega solo vía '
        'cancelarDescarga()', () {
      final i = controlador.indexOf('Future<void> descartar() async {');
      expect(i, isNonNegative);
      final tramo = controlador.substring(i, i + 1100);
      expect(tramo, contains('cancelarDescarga();'));
      expect('descargaNativaCancelar()'.allMatches(tramo).length, 0,
          reason: 'la doble cancelación nativa literal debe '
              'desaparecer de descartar()');
    });
  });
}
