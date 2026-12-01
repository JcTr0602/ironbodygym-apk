/// G41 (AUD-CONFIRMACIONES A3): el cortacircuitos del FGS
/// no debe contar la retención como «sin progreso». La op
/// de cobro cuenta como pendiente en el resultado del push
/// pero no es reclamable hasta que vence su ventana de
/// 15 s: con ticks de 5 s y un límite de 3, el servicio se
/// apagaba a los ~15-20 s, justo antes de poder subirla.
///
/// - decisionTickFgs gana la entrada `esperandoRetencion`:
///   ese tick ESPERA (ni cuenta ni detiene).
/// - LocalDb.hayRetencionPorVencer define «retención»:
///   'pendiente' sin intentos con vencimiento dentro de
///   60 s — un backoff (intentos > 0) o la pausa del
///   candado (+6 h) no son retención.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos_foreground.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _prepararBd() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  await LocalDb.resetParaTest();
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('$dbPath$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  group('A3 · decisionTickFgs con retención', () {
    test('sin progreso por retención: espera, no cortocircuita', () {
      // El caso exacto: al tercer tick la retención aún no
      // venció; sin A3 esto era detenerCortacircuitos.
      expect(
          decisionTickFgs(
              progreso: 0,
              quedan: true,
              ticksSinProgreso: 2,
              esperandoRetencion: true),
          DecisionTickFgs.esperarRetencion);
    });

    test('sin la señal de retención, el cortacircuitos sigue igual',
        () {
      expect(
          decisionTickFgs(
              progreso: 0, quedan: true, ticksSinProgreso: 2),
          DecisionTickFgs.detenerCortacircuitos);
      expect(
          decisionTickFgs(
              progreso: 0, quedan: true, ticksSinProgreso: 0),
          DecisionTickFgs.contarSinProgreso);
    });

    test('con progreso manda el progreso, retención o no', () {
      expect(
          decisionTickFgs(
              progreso: 1,
              quedan: true,
              ticksSinProgreso: 2,
              esperandoRetencion: true),
          DecisionTickFgs.seguir);
    });

    test('sin trabajo manda la parada por terminado', () {
      expect(
          decisionTickFgs(
              progreso: 0,
              quedan: false,
              ticksSinProgreso: 0,
              esperandoRetencion: true),
          DecisionTickFgs.detenerTerminado);
    });
  });

  group('A3 · hayRetencionPorVencer (BD)', () {
    setUp(_prepararBd);

    test('sin ops no hay retención', () async {
      expect(await LocalDb.instance.hayRetencionPorVencer(), isFalse);
    });

    test('la op de cobro retenida 15 s cuenta como retención',
        () async {
      await LocalDb.instance.queueOp(
        opUuid: 'g41-a3-0000-4000-8000-000000000001',
        tipo: 'pago_mensual',
        payload: {'cliente_id': 1},
        retenerHastaIso:
            isoHabana(ahoraHabana().add(const Duration(seconds: 15))),
      );
      expect(await LocalDb.instance.hayRetencionPorVencer(), isTrue);
    });

    test('un backoff (intentos > 0) no es retención', () async {
      const uuid = 'g41-a3-0000-4000-8000-000000000002';
      await LocalDb.instance.queueOp(
        opUuid: uuid,
        tipo: 'pago_mensual',
        payload: {'cliente_id': 1},
        retenerHastaIso:
            isoHabana(ahoraHabana().add(const Duration(seconds: 15))),
      );
      final d = await LocalDb.instance.db;
      await d.update('ops_queue', {'intentos': 2},
          where: 'op_uuid = ?', whereArgs: [uuid]);
      expect(await LocalDb.instance.hayRetencionPorVencer(), isFalse);
    });

    test('la pausa del candado (+6 h) queda fuera de la ventana',
        () async {
      await LocalDb.instance.queueOp(
        opUuid: 'g41-a3-0000-4000-8000-000000000003',
        tipo: 'pago_mensual',
        payload: {'cliente_id': 1},
        retenerHastaIso:
            isoHabana(ahoraHabana().add(const Duration(hours: 6))),
      );
      expect(await LocalDb.instance.hayRetencionPorVencer(), isFalse);
    });

    test('una retención ya vencida no cuenta (ya es reclamable)',
        () async {
      await LocalDb.instance.queueOp(
        opUuid: 'g41-a3-0000-4000-8000-000000000004',
        tipo: 'pago_mensual',
        payload: {'cliente_id': 1},
        retenerHastaIso: isoHabana(
            ahoraHabana().subtract(const Duration(seconds: 5))),
      );
      expect(await LocalDb.instance.hayRetencionPorVencer(), isFalse);
    });

    test('una op en error con backoff no es retención', () async {
      const uuid = 'g41-a3-0000-4000-8000-000000000005';
      await LocalDb.instance.queueOp(
        opUuid: uuid,
        tipo: 'pago_mensual',
        payload: {'cliente_id': 1},
        retenerHastaIso:
            isoHabana(ahoraHabana().add(const Duration(seconds: 30))),
      );
      final d = await LocalDb.instance.db;
      await d.update('ops_queue', {'estado': 'error', 'intentos': 1},
          where: 'op_uuid = ?', whereArgs: [uuid]);
      expect(await LocalDb.instance.hayRetencionPorVencer(), isFalse);
    });
  });
}
