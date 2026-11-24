/// 1.39 (Hydrogen H-06, adjudicado CONFIRMADO): el
/// segmento «Atrasados» de la tira anunciaba el TOTAL
/// (leves + más de 30 días) pero aterrizaba en UNA sola
/// pestaña — la del grupo dominante según
/// `urgenciaVencimientos` — escondiendo el otro grupo
/// contado en la cifra.
///
/// La corrección: el segmento se parte por urgencia. Un
/// segmento por grupo, cada uno con SU conteo y SU
/// pestaña (el vocabulario de las pestañas de Listas:
/// «Atrasados -30d» → pestaña 2, «Atrasados +30d» →
/// pestaña 3), y cada grupo en cero no pinta segmento.
/// El oráculo `urgenciaVencimientos` no se toca: sigue
/// mandando en el color por grupo y en el Dashboard.
///
/// Verificación: contratos de fuente sobre
/// _datosFilasAtencion (el arnés de la Home ensamblada
/// no aterriza _cargar bajo FakeAsync: limitación
/// conocida de la casa) + el oráculo puro, que ya fija
/// home_vencimientos_test.dart.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';

void main() {
  final home = File('lib/ui/home.dart').readAsStringSync();

  group('H-06: la cifra y el aterrizaje coinciden', () {
    test('ya no existe el segmento único con el total', () {
      expect(home, isNot(contains("texto: 'Atrasados', conteo: _atras,")));
    });

    test('un segmento por grupo, con su conteo propio', () {
      expect(home, contains("texto: 'Atrasados -30d', conteo: leves"));
      expect(home, contains("texto: 'Atrasados +30d', conteo: _atras30"));
    });

    test('cada segmento nace solo si su grupo tiene '
        'alguien (regla de cero)', () {
      expect(home, contains('if (leves > 0)'));
      expect(home, contains('if (_atras30 > 0)'));
    });

    test('el desglose conserva el total: leves = total '
        'menos los de +30 días', () {
      expect(home, contains('final leves = _atras - _atras30;'));
    });

    test('el oráculo sigue dando la pestaña de cada '
        'grupo por separado', () {
      expect(
          urgenciaVencimientos(atrasLeve: 4, atras30: 0).tabInicial,
          2);
      expect(
          urgenciaVencimientos(atrasLeve: 0, atras30: 4).tabInicial,
          3);
    });
  });
}
