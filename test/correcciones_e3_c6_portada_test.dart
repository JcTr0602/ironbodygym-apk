/// 1.35 (corrección E3, C6-01 del Yunque de Cambios): la
/// portada del dueño anunciaba el mismo pendiente dos
/// veces — adelantos y rellenos en «Por Decidir» Y en la
/// tarjeta del Buzón.
///
/// 1.39 (principal nueva — DECISIÓN DE JC, 2026-11-22):
/// la regla E3 queda SUPERADA y este archivo pasa a
/// fijar la nueva: «Pomos por rellenar» y «Adelantos por
/// responder» viven SOLO en el Buzón. La tarjeta del
/// Buzón de la portada anuncia las CUATRO partes
/// (`partes`, con su etiqueta corta para la rejilla) y
/// existe con que una traiga algo (`hay`, tras la
/// guarda de verificado H-C2); la bandeja «Por Decidir»
/// ya no recibe los conteos de rellenos/adelantos ni
/// pinta sus filas. Los getters `partesPortada` y
/// `hayPortada` de la regla anterior se retiraron.
///
/// Se conserva de E3 lo que sigue vigente: la tira de
/// alertas no trae «Esperando atención» ni la fila
/// «Incidencias» (su voz única es la insignia de
/// urgencias de la barra y Por Decidir).
///
/// Verificación: getters puros de ConteoBuzon (probados
/// directamente) + contratos de fuente del cableado en
/// home.dart y por_decidir.dart, como en la versión
/// anterior de este archivo (el arnés de la Home
/// ensamblada no aterriza los valores de _cargar bajo
/// FakeAsync: limitación conocida de la casa).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/buzon_dueno.dart';

void main() {
  group('1.39: la voz del Buzón en la portada', () {
    test('partes: las cuatro, en su orden, con su '
        'etiqueta corta de rejilla', () {
      const b = ConteoBuzon(
          reservas: 2, adelantos: 3, rellenos: 1, conciliaciones: 4);
      expect(
          b.partes.map((p) => p.destino).toList(),
          [
            DestinoBuzon.reservas,
            DestinoBuzon.adelantos,
            DestinoBuzon.rellenos,
            DestinoBuzon.conciliaciones,
          ]);
      expect(
          b.partes.map((p) => p.etiqueta).toList(),
          [
            // F2F-13 (107-11): un nombre por pendiente en
            // rejilla, texto y banner.
            'Reservas por responder',
            'Adelantos por responder',
            'Solicitudes de relleno de pomos',
            'Transferencias por comprobar',
          ]);
      expect(b.total, 10);
      expect(b.hay, isTrue);
    });

    test('hay: con SOLO adelantos o SOLO rellenos el '
        'Buzón SÍ existe (su único sitio desde la 1.39)',
        () {
      expect(const ConteoBuzon(adelantos: 2).hay, isTrue);
      expect(const ConteoBuzon(rellenos: 1).hay, isTrue);
      expect(const ConteoBuzon().hay, isFalse);
    });
  });

  group('1.39: el cableado de la portada', () {
    final home = File('lib/ui/home.dart').readAsStringSync();
    final bandeja =
        File('lib/ui/por_decidir.dart').readAsStringSync();

    test('la tarjeta del Buzón itera partes entero y su '
        'presencia la manda hay tras el verificado', () {
      expect(home, contains('_buzon.partes'));
      // Reconciliado en INT-E3 citando E3-G (dirección
      // G-A): la tarjeta propia del Buzón murió; su rejilla
      // vive dentro del bloque ACCIÓN y la presencia la
      // sigue mandando el verificado && hay, ahora como
      // variable local del bloque.
      expect(home,
          contains('final hayBuzon = _buzon.verificado && _buzon.hay;'));
      expect(home, isNot(contains('partesPortada')));
      expect(home, isNot(contains('hayPortada')));
    });

    test('la bandeja ya no recibe rellenos ni adelantos '
        'ni pinta sus filas', () {
      expect(home, isNot(contains('rellenos: _buzon.rellenos')));
      expect(home, isNot(contains('adelantos: _buzon.adelantos')));
      expect(bandeja, isNot(contains("'Pomos por rellenar'")));
      expect(bandeja, isNot(contains("'Adelantos por responder'")));
    });

    test('la tira ya no trae «Esperando atención» ni la '
        'fila «Incidencias» (de E3, sigue vigente)', () {
      expect(home, isNot(contains('Esperando atención')));
      expect(home, isNot(contains("texto: 'Incidencias'")));
    });
  });
}
