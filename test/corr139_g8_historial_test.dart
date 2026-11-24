/// 1.39 G8-02 (consolidado nº12, dinero): el historial por
/// entrenador agrupa por IDENTIDAD (no por el nombre en
/// texto) y suma los pagos diarios del mes como el detalle.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/historial_entrenador.dart';

Map<String, dynamic> _pago({
  required int tid,
  required String nombre,
  required double monto,
  int cliente = 10,
}) =>
    {
      'cliente_id': cliente,
      'monto': monto,
      'telegram_user_id': tid,
      'registrado_por_nombre': nombre,
      'registrado_por': nombre,
    };

void main() {
  group('agregarCobradoPorEntrenador por identidad', () {
    test('dos tocayos con distinto telegram_id NO se mezclan', () {
      final agg = agregarCobradoPorEntrenador(
        [
          _pago(tid: 111, nombre: 'Gabriel', monto: 2000),
          _pago(tid: 222, nombre: 'Gabriel', monto: 3000),
        ],
        const {},
        const {},
      );
      expect(agg.cobrado, {'tid:111': 2000.0, 'tid:222': 3000.0});
      expect(agg.nombres['tid:111'], 'Gabriel');
      expect(agg.nombres['tid:222'], 'Gabriel');
    });

    test('la misma persona con nombre en otra capitalización '
        'no se parte en dos', () {
      final agg = agregarCobradoPorEntrenador(
        [
          _pago(tid: 111, nombre: 'Gabriel', monto: 2000),
          _pago(tid: 111, nombre: 'gabriel ', monto: 500),
        ],
        const {},
        const {},
      );
      expect(agg.cobrado, {'tid:111': 2500.0});
      expect(agg.numPagos, {'tid:111': 2});
    });

    test('fila vieja sin ID resuelve por el mapa nombre→ID', () {
      final agg = agregarCobradoPorEntrenador(
        [
          {
            'cliente_id': 10,
            'monto': 1000.0,
            'registrado_por_nombre': 'Duany',
            'registrado_por': 'Duany',
          },
        ],
        const {},
        const {},
        tidPorNombre: const {'duany': 333},
        nombresCanon: const {333: 'Duany'},
      );
      expect(agg.cobrado, {'tid:333': 1000.0});
    });

    test('suma los diarios del mes y no los de otro mes', () {
      final agg = agregarCobradoPorEntrenador(
        [_pago(tid: 111, nombre: 'Gabriel', monto: 20000)],
        const {},
        const {},
        diarios: [
          {
            'registrado_por': 111,
            'registrado_por_nombre': 'Gabriel',
            'total': 4000.0,
            'fecha': '2026-11-10',
          },
          {
            'registrado_por': 111,
            'registrado_por_nombre': 'Gabriel',
            'total': 7777.0,
            'fecha': '2026-10-31',
          },
        ],
        prefijoMes: '2026-11',
      );
      expect(agg.cobrado['tid:111'], 24000.0,
          reason: 'la tarjeta debe decir lo mismo que el '
              'detalle: 20000 + 4000 de diarios');
    });

    test('Casa y anulados siguen fuera', () {
      final agg = agregarCobradoPorEntrenador(
        [
          _pago(tid: 111, nombre: 'Gabriel', monto: 2000, cliente: 90),
          {..._pago(tid: 111, nombre: 'Gabriel', monto: 3000), 'anulado': 1},
        ],
        const {},
        const {90},
      );
      expect(agg.cobrado, isEmpty);
    });
  });

  test('claveIdentidadPorNombre: con mapa da tid, sin mapa da nom', () {
    expect(
        claveIdentidadPorNombre(' Gabriel ',
            tidPorNombre: const {'gabriel': 111}),
        'tid:111');
    expect(claveIdentidadPorNombre('Gabriel'), 'nom:gabriel');
    expect(claveIdentidadPorNombre('Desconocido'), 'nom:desconocido');
  });
}
