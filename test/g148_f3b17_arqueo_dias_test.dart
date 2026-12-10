/// F3B-17 (1.48): el historial de liquidaciones del
/// detalle de arqueo se agrupa por día de negocio
/// habanero, con totales entregados por moneda y sin
/// mezclar CUP con USD.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/arqueo.dart';

void main() {
  group('F3B-17 · agruparHistorialPorDia', () {
    test('agrupa por día habanero y suma por moneda sin mezclar', () {
      final grupos = agruparHistorialPorDia([
        {
          'creada_en': '2026-12-10T15:00:00Z',
          'moneda': 'CUP',
          'monto_entregado': 1000,
        },
        {
          'creada_en': '2026-12-10T18:30:00Z',
          'moneda': 'USD',
          'monto_entregado': 20,
        },
        {
          'creada_en': '2026-12-09T15:00:00Z',
          'moneda': 'CUP',
          'monto_entregado': 500,
        },
      ]);
      expect(grupos, hasLength(2));
      expect(grupos.first.dia, '2026-12-10');
      expect(grupos.first.filas, hasLength(2));
      expect(grupos.first.entregadoCup, 1000);
      expect(grupos.first.entregadoUsd, 20);
      expect(grupos.last.dia, '2026-12-09');
      expect(grupos.last.entregadoCup, 500);
      expect(grupos.last.entregadoUsd, 0);
    });

    test('la noche UTC cae en su día habanero, no en el del prefijo', () {
      // 2026-12-10T02:00Z = 2026-12-09 21:00 en La Habana.
      final grupos = agruparHistorialPorDia([
        {
          'creada_en': '2026-12-10T02:00:00Z',
          'moneda': 'CUP',
          'monto_entregado': 10,
        },
      ]);
      expect(grupos.single.dia, '2026-12-09');
    });

    test('sin historial, sin grupos', () {
      expect(agruparHistorialPorDia(const []), isEmpty);
    });
  });
}
