/// Auditoría de Actividad 1.52 (AUDITORIA_ACTIVIDAD_152.md)
/// — tests PUROS de las curas S:
///
/// - A-02: el respaldo por texto de esFiadoActividad ya no
///   marca fiado un SALDO («saldar fiado…», «fiado saldado:
///   …»): es dinero cobrado aunque el puente no estampe el
///   campo estructurado.
/// - A-05: agruparActividadPorDia ordena los GRUPOS por día
///   ISO descendente tras agrupar: «Ayer» nunca sale encima
///   de «Hoy» por una sync tardía.
/// (A-07 vive en aud_act_152_metodo_test.dart.)
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';

void main() {
  group('AUD-ACT-152 A-02 · esFiadoActividad sin campo', () {
    test('el detalle local de saldar_fiado NO es fiado', () {
      // _detalleOpLocal no tiene caso para
      // saldar_fiado_suplemento: su detalle cae al default
      // «saldar fiado suplemento». Contiene «fiado» y no
      // contiene «pagado»: el respaldo viejo lo excluía del
      // total cobrado hasta que la op subía.
      expect(
          esFiadoActividad({'detalle': 'saldar fiado suplemento'}),
          isFalse);
    });

    test('«fiado saldado: …» sin campo tampoco es fiado', () {
      expect(
          esFiadoActividad(
              {'detalle': 'fiado saldado: Whey x3 — 100 CUP'}),
          isFalse);
    });

    test('el fiado vivo sigue siendo fiado', () {
      expect(esFiadoActividad({'detalle': 'Venta al fiado de Whey'}),
          isTrue);
      expect(esFiadoActividad({'detalle': 'fiado pagado ayer'}),
          isFalse);
      expect(esFiadoActividad({'detalle': 'un cliente confiado'}),
          isFalse);
    });
  });

  group('AUD-ACT-152 A-05 · orden de grupos por día', () {
    final ahora = DateTime(2026, 12, 18, 20, 0);

    test('«Ayer» no sale encima de «Hoy» tras una sync tardía',
        () {
      // La lista llega ordenada por instante de SUBIDA: el
      // cobro offline de ayer (subido hoy 09:00) precede al
      // cobro de hoy (subido 08:05). Agrupar por primera
      // aparición creaba el grupo «Ayer» antes que «Hoy».
      final g = agruparActividadPorDia([
        {
          'ts': '2026-12-18 09:00:00',
          'captura_ts': '2026-12-17 19:00:00'
        },
        {
          'ts': '2026-12-18 08:05:00',
          'captura_ts': '2026-12-18 08:05:00'
        },
      ], ahora);
      expect(g.map((e) => e.key).toList(), ['Hoy', 'Ayer']);
      // Dentro del grupo manda el orden de la lista (orden
      // real de aplicación, decisión documentada).
      expect(g.first.value.single['captura_ts'],
          '2026-12-18 08:05:00');
    });

    test('tres días mezclados salen en orden descendente', () {
      final g = agruparActividadPorDia([
        {'ts': '2026-12-18 09:00:00', 'captura_ts': '2026-12-16 10:00:00'},
        {'ts': '2026-12-18 09:01:00', 'captura_ts': '2026-12-18 07:00:00'},
        {'ts': '2026-12-18 09:02:00', 'captura_ts': '2026-12-17 10:00:00'},
      ], ahora);
      expect(g.map((e) => e.key).toList(),
          ['Hoy', 'Ayer', '16/12/2026']);
    });
  });

}
