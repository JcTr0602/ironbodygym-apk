/// Argón M4A-06 (adjudicado, núcleo CONFIRMADO): bug de
/// calendario de `isoHabana` en la ventana exacta del
/// fall-back.
///
/// El primer domingo de noviembre la hora habanera
/// 00:00–00:59 ocurre dos veces (04:00–04:59 UTC con
/// −04:00 y 05:00–05:59 UTC con −05:00). Con el instante
/// real en la segunda pasada (p. ej. 2026-11-01T05:30Z),
/// ahoraHabana() da la pared 00:30 correcta, pero
/// isoHabana re-evaluaba el offset una sola vez y emitía
/// «2026-11-01T00:30:00-04:00» = 04:30Z: el sello
/// denotaba un instante 1 h en el pasado (enviada_ts,
/// reclamada_en y demás sellos de «ahora»).
///
/// Discriminantes:
/// - M4A06-D1: la pared ambigua 2026-11-01 00:30 emite
///   −05:00 y su instante parseado es 05:30Z (la segunda
///   ocurrencia, la preferencia documentada de la casa).
///   Sin corregir emitía −04:00 (04:30Z).
/// - M4A06-D2: haceX cruzando el cambio: del instante
///   04:45Z (pared 00:45 −04:00) a la pared 01:15 (−05:00
///   = 06:15Z) pasaron 1 h 30 reales; la resta de
///   wall-clocks decía 30 min.
/// - Controles: las demás horas del año no cambian.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ultimo_sync.dart';

void main() {
  group('M4A-06 · isoHabana en el fall-back', () {
    test('M4A06-D1: la pared ambigua 00:30 del 2026-11-01 '
        'emite −05:00 (segunda ocurrencia)', () {
      final s = isoHabana(DateTime(2026, 11, 1, 0, 30));
      expect(s, '2026-11-01T00:30:00-05:00',
          reason: 'el offset vigente en el instante '
              'destino (05:30Z) es el estándar');
      expect(DateTime.parse(s), DateTime.utc(2026, 11, 1, 5, 30),
          reason: 'el sello parseado denota el instante '
              'real, no 1 h en el pasado');
      expect(instanteUtcDeHabana(DateTime(2026, 11, 1, 0, 30)),
          DateTime.utc(2026, 11, 1, 5, 30));
      expect(instanteUtcDeHabana(DateTime(2026, 11, 1, 0, 0)),
          DateTime.utc(2026, 11, 1, 5, 0),
          reason: 'la segunda pasada empieza a las 05:00Z');
    });

    test('controles: el resto de horas no cambia', () {
      // La 01:30 del día del fall-back ocurre una sola
      // vez (estándar): 06:30Z.
      expect(isoHabana(DateTime(2026, 11, 1, 1, 30)),
          '2026-11-01T01:30:00-05:00');
      // La víspera sigue en verano: 23:30 −04:00 = 03:30Z.
      expect(isoHabana(DateTime(2026, 10, 31, 23, 30)),
          '2026-10-31T23:30:00-04:00');
      // Verano e invierno plenos.
      expect(isoHabana(DateTime(2026, 6, 15, 12, 0)),
          '2026-06-15T12:00:00-04:00');
      expect(isoHabana(DateTime(2026, 1, 15, 12, 0)),
          '2026-01-15T12:00:00-05:00');
      // Spring-forward 2027 (segundo domingo de marzo =
      // 14): la 01:30 ya es CDT: 05:30Z.
      expect(isoHabana(DateTime(2027, 3, 14, 1, 30)),
          '2027-03-14T01:30:00-04:00');
      // Ida y vuelta fuera de la ventana ambigua.
      final pared = DateTime(2026, 11, 1, 3, 45);
      expect(aHabana(instanteUtcDeHabana(pared)), pared);
    });

    test('M4A06-D2: haceX mide el tiempo REAL al cruzar '
        'el fall-back', () {
      // Última sync: 04:45Z (pared 00:45 con −04:00).
      // Ahora: pared 01:15 (−05:00) = 06:15Z.
      // Tiempo real transcurrido: 1 h 30 → «hace 1 h».
      // La resta de wall-clocks decía 30 min.
      expect(
          haceX('2026-11-01T00:45:00-04:00',
              DateTime(2026, 11, 1, 1, 15)),
          'hace 1 h');
      // Control sin cambio de hora de por medio.
      expect(
          haceX('2026-10-24T19:12:00-04:00',
              DateTime(2026, 10, 24, 19, 42)),
          'hace 30 min');
    });
  });
}
