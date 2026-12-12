/// 1.49 Oleada 2 · ALTA-A9: equivalencia de las pasadas
/// únicas nuevas contra las vías que sustituyen.
///
/// - A9c-01: `conteosVisitasPorInvitados` (una consulta
///   agrupada) devuelve lo mismo que `conteoVisitasPorInvitado`
///   invitado a invitado.
/// - A9b-02: `comisionesPorMesDesdeVentasMulti` (una pasada)
///   suma lo mismo que la composición anterior tid × mes
///   sobre `comisionDosisDesdeVentas`, también con tids
///   duplicados y con la lista vacía.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/nomina_calc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  setUp(() async {
    await LocalDb.resetParaTest();
  });

  group('A9c-01 conteos de visitas en lote', () {
    test('el lote coincide con el conteo invitado a invitado',
        () async {
      final db = LocalDb.instance;
      const desde = '2026-11-01T00:00:00';
      Future<void> visita(String id, String ts) =>
          db.registrarVisitaInvitado(
              clave: 'k-$id', invitadoId: id, nombre: 'N', tsIso: ts);
      await visita('uuid-ana', '2026-11-05T10:00:00');
      await visita('uuid-ana', '2026-11-20T10:00:00');
      await visita('uuid-ana', '2026-10-01T10:00:00'); // fuera
      await visita('uuid-beto', '2026-11-03T09:00:00');
      // Una visita sin dueño no cuenta para nadie.
      await db.registrarVisitaInvitado(
          clave: 'k-x', invitadoId: null, nombre: 'X',
          tsIso: '2026-11-04T10:00:00');

      final lote = await db.conteosVisitasPorInvitados(
          ['uuid-ana', 'uuid-beto', 'uuid-nadie', ''], desde);
      expect(lote['uuid-ana'],
          await db.conteoVisitasPorInvitado('uuid-ana', desde));
      expect(lote['uuid-ana'], 2);
      expect(lote['uuid-beto'],
          await db.conteoVisitasPorInvitado('uuid-beto', desde));
      expect(lote['uuid-beto'], 1);
      expect(lote.containsKey('uuid-nadie'), isFalse);
      expect(lote.containsKey(''), isFalse);
    });
  });

  group('A9b-02 comisiones por mes en una pasada', () {
    final ventas = <Map<String, dynamic>>[
      // Duany (111) gana por comision_entrenador_id aunque
      // registró el dueño.
      {
        'registrado_por': 999,
        'comision_entrenador_id': 111,
        'fecha': '2026-10-05T10:00:00',
        'cantidad': 2,
        'comision_unitaria': 50,
        'comision_monto': null,
      },
      // Gabriel (222) registra y gana; snapshot manda.
      {
        'registrado_por': 222,
        'fecha': '2026-10-07T10:00:00',
        'cantidad': 1,
        'comision_unitaria': 50,
        'comision_monto': 80,
      },
      // Reverso de Duany en noviembre (resta en su mes).
      {
        'registrado_por': 111,
        'fecha': '2026-11-02T10:00:00',
        'cantidad': -1,
        'comision_unitaria': 50,
        'comision_monto': 50,
      },
      // Casa: nunca comisión.
      {
        'registrado_por': 111,
        'fecha': '2026-10-09T10:00:00',
        'cantidad': 3,
        'comision_unitaria': 50,
        'casa': 1,
      },
      // De un tercero: no entra en ninguna de las dos cubetas.
      {
        'registrado_por': 333,
        'fecha': '2026-10-10T10:00:00',
        'cantidad': 5,
        'comision_unitaria': 50,
      },
      // Fecha no interpretable: fuera.
      {
        'registrado_por': 111,
        'fecha': 'no-es-fecha',
        'cantidad': 1,
        'comision_unitaria': 50,
      },
    ];

    Map<String, double> viaClasica(List<int> tids) {
      final out = <String, double>{};
      for (final tid in tids) {
        final parcial = NominaCalc.comisionesPorMesDesdeVentas(
            ventas, tid, '2026-10', '2026-11');
        parcial.forEach((m, v) => out[m] = (out[m] ?? 0) + v);
      }
      return out;
    }

    test('multi == tid × mes clásico', () {
      final multi = NominaCalc.comisionesPorMesDesdeVentasMulti(
          ventas, [111, 222], '2026-10', '2026-11');
      expect(multi, viaClasica([111, 222]));
      expect(multi['2026-10'], 100 + 80);
      expect(multi['2026-11'], -50);
    });

    test('tid duplicado suma por ocurrencia, como el clásico', () {
      final multi = NominaCalc.comisionesPorMesDesdeVentasMulti(
          ventas, [111, 111], '2026-10', '2026-11');
      expect(multi, viaClasica([111, 111]));
    });

    test('sin tids, mapa vacío (como el clásico)', () {
      expect(
          NominaCalc.comisionesPorMesDesdeVentasMulti(
              ventas, const [], '2026-10', '2026-11'),
          isEmpty);
    });

    test('un solo tid: la vía simple también coincide', () {
      expect(
          NominaCalc.comisionesPorMesDesdeVentas(
              ventas, 222, '2026-10', '2026-11'),
          {'2026-10': 80.0, '2026-11': 0.0});
    });
  });
}
