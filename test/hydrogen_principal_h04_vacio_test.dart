/// 1.39 (Hydrogen H-04, adjudicado CONFIRMADO): con
/// todos los bloques ocultos, la principal pintaba a la
/// vez la tarjeta «Mostrador al día» (la Zona 2 no la
/// gobierna ningún bloque) y el texto de vacío «Ocultaste
/// todos los bloques…» — dos textos que se contradicen.
/// Y el texto de vacío afirmaba ««Por Decidir» sigue
/// visible arriba» sin condición, aunque la bandeja sin
/// contenido va montada e INVISIBLE: no está visible en
/// absoluto.
///
/// La corrección: con todos los bloques ocultos la
/// tarjeta del día en cero no se pinta (manda el texto
/// de vacío, y el espejo de aire de la zona sigue la
/// misma condición); y el texto de vacío solo dice
/// «sigue visible arriba» si la bandeja tiene contenido
/// — sin contenido dice «sigue activa», que es lo
/// verdadero.
///
/// Verificación: contratos de fuente sobre home.dart.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final home = File('lib/ui/home.dart').readAsStringSync();

  group('H-04: textos que no se contradicen', () {
    test('el día en cero no se pinta con todo oculto',
        () {
      expect(
          home,
          contains('_esDiaCeroDueno && !hayAccion && '
              '_bloquesHoy.isNotEmpty'));
    });

    test('el espejo de aire sigue la misma condición',
        () {
      expect(
          home,
          contains('(_esDiaCeroDueno && '
              '_bloquesHoy.isNotEmpty))'));
    });

    test('el texto de vacío se condiciona al contenido '
        'de la bandeja', () {
      expect(home, contains('porDecidirTiene: _bandejaTiene'));
      expect(home, contains('porDecidirTiene\n'
          '                          ? \'Ocultaste todos los bloques'));
      expect(home, contains('«Por Decidir» sigue activa: se '));
      // La forma «visible» se conserva para cuando sí
      // hay bandeja pintada (pin 136-329).
      expect(home, contains('«Por Decidir» sigue visible arriba.'));
    });
  });
}
