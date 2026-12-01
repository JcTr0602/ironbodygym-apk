/// G41 (AUD-CONFIRMACIONES C2): la edad de una op
/// 'enviada' se mide desde el envío, no desde el encolado.
/// En el caso espina la fila decía «hace 41 minutos» de
/// una op que llevaba segundos en confirmación: todo el
/// tiempo quemado ANTES de subir se le atribuía a la
/// confirmación.
///
/// Contrato de textoEdadOpCola: para 'enviada' con sello
/// de envío legible, la fila dice los dos tiempos
/// («encolada hace X · enviada hace Y»); para el resto,
/// el comportamiento de siempre.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/cola.dart';

void main() {
  group('C2 · textoEdadOpCola', () {
    test('el caso espina: encolada hace 41 min, enviada ahora', () {
      final ahora = ahoraHabana();
      final creada =
          isoHabana(ahora.subtract(const Duration(minutes: 41)));
      final enviada = isoHabana(ahora);
      expect(
          textoEdadOpCola(
              estado: 'enviada', creadaTs: creada, enviadaTs: enviada),
          'encolada hace 41 minutos · enviada ahora mismo');
    });

    test('enviada sin sello de envío: el comportamiento de siempre',
        () {
      final ahora = ahoraHabana();
      final creada =
          isoHabana(ahora.subtract(const Duration(minutes: 41)));
      expect(
          textoEdadOpCola(
              estado: 'enviada', creadaTs: creada, enviadaTs: null),
          'hace 41 minutos');
      expect(
          textoEdadOpCola(
              estado: 'enviada', creadaTs: creada, enviadaTs: ''),
          'hace 41 minutos');
    });

    test('una pendiente no usa el sello de envío aunque exista', () {
      final ahora = ahoraHabana();
      final creada =
          isoHabana(ahora.subtract(const Duration(hours: 2)));
      final enviada = isoHabana(ahora);
      expect(
          textoEdadOpCola(
              estado: 'pendiente',
              creadaTs: creada,
              enviadaTs: enviada),
          'hace 2 horas');
    });

    test('sello de encolado ilegible: sale el crudo recortado', () {
      expect(
          textoEdadOpCola(
              estado: 'pendiente',
              creadaTs: 'no-es-fecha-ni-de-cerca',
              enviadaTs: null),
          'no-es-fecha-ni-d');
    });

    test('enviada con encolado ilegible pero envío legible', () {
      final ahora = ahoraHabana();
      final enviada =
          isoHabana(ahora.subtract(const Duration(minutes: 3)));
      expect(
          textoEdadOpCola(
              estado: 'enviada',
              creadaTs: 'basura',
              enviadaTs: enviada),
          'enviada hace 3 minutos');
    });
  });
}
