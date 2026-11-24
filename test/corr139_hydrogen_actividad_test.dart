// 1.39 · Adjudicación Hydrogen H1-06: el actor visible de
// una op de la cola fusionada en Actividad.
//
// Antes: firmaTexto ?? directorio[tid] ?? «Otra cuenta» —
// una op PROPIA sin firma de texto, con el telegram_id de
// la sesión estampado pero aún ausente del directorio
// (la meta usuarios_apk se puebla con el uso), salía
// etiquetada «Otra cuenta» en el teléfono de su autor.

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';

void main() {
  group('H1-06 · actorVisibleDeOpEnCola', () {
    test('la firma de texto manda sobre todo', () {
      expect(
        actorVisibleDeOpEnCola(
          firmaTexto: 'Duany',
          tidOp: 111,
          nombresPorTid: const {111: 'Otro Nombre'},
          miTelegramId: 111,
          miNombre: 'Yo Mismo',
        ),
        'Duany',
      );
    });

    test('sin firma, el directorio manda', () {
      expect(
        actorVisibleDeOpEnCola(
          firmaTexto: null,
          tidOp: 222,
          nombresPorTid: const {222: 'Gabriel'},
          miTelegramId: 111,
          miNombre: 'Yo Mismo',
        ),
        'Gabriel',
      );
    });

    test('op PROPIA sin firma y sin directorio: sale MI '
        'nombre, no «Otra cuenta» (el defecto cazado)', () {
      expect(
        actorVisibleDeOpEnCola(
          firmaTexto: null,
          tidOp: 111,
          nombresPorTid: const {},
          miTelegramId: 111,
          miNombre: 'Julio César',
        ),
        'Julio César',
      );
    });

    test('op AJENA sin firma y sin directorio: «Otra '
        'cuenta» se conserva', () {
      expect(
        actorVisibleDeOpEnCola(
          firmaTexto: null,
          tidOp: 999,
          nombresPorTid: const {},
          miTelegramId: 111,
          miNombre: 'Julio César',
        ),
        'Otra cuenta',
      );
    });

    test('sin telegram_id no hay actor', () {
      expect(
        actorVisibleDeOpEnCola(
          firmaTexto: null,
          tidOp: null,
          nombresPorTid: const {},
          miTelegramId: 111,
          miNombre: 'Julio César',
        ),
        '',
      );
    });

    test('un tocayo NO hereda mi identidad: la coincidencia '
        'es por id numérico, no por nombre (G11-01 intacta)',
        () {
      // El directorio trae a OTRO con mi mismo nombre pero
      // su id: manda el directorio, no mi sesión.
      expect(
        actorVisibleDeOpEnCola(
          firmaTexto: null,
          tidOp: 555,
          nombresPorTid: const {555: 'Julio César'},
          miTelegramId: 111,
          miNombre: 'Julio César',
        ),
        'Julio César',
      );
      // Y sin directorio, un id ajeno jamás cae en mi
      // nombre aunque el nombre coincida.
      expect(
        actorVisibleDeOpEnCola(
          firmaTexto: null,
          tidOp: 555,
          nombresPorTid: const {},
          miTelegramId: 111,
          miNombre: 'Julio César',
        ),
        'Otra cuenta',
      );
    });
  });
}
