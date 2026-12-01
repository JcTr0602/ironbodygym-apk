/// G41 (AUD-CONFIRMACIONES A1): la op de cobro nace
/// retenida 15 s (ventana de Deshacer) y ningún gatillo la
/// recogía al vencer — el caso espina del 2026-11-30 pasó
/// 41 min encolada hasta que Jc reabrió la app.
///
/// - A1: temporizador de vencimiento — la decisión de
///   demora es pura (demoraEmpujePorVencimiento), la
///   consulta del vencimiento más próximo vive en LocalDb
///   (proximoVencimientoReintento) y el motor arma UN
///   temporizador coalescido que dispara pushEnSegundoPlano.
/// - A2: el encolado crítico invoca el gancho del FGS
///   (arrancarSegundoPlanoSiToca) con la misma forma que
///   push(): sin esperar y con el error consumido; sin
///   gancho registrado es un no-op.
library;

import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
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
  group('A1 · demoraEmpujePorVencimiento (pura)', () {
    final ahora = DateTime(2026, 11, 30, 16, 0, 0);

    test('sin vencimiento no se arma nada', () {
      expect(demoraEmpujePorVencimiento(null, ahora), isNull);
    });

    test('la retención de 15 s dispara a los 16 s (vencimiento + 1 s)',
        () {
      final vence = ahora.add(const Duration(seconds: 15));
      expect(demoraEmpujePorVencimiento(vence, ahora),
          const Duration(seconds: 16));
    });

    test('vencimiento ya pasado no se arma (anti-giro)', () {
      // El push que acaba de correr ya lo intentó; re-empujar
      // en el acto giraría en caliente sin conexión.
      final vence = ahora.subtract(const Duration(seconds: 30));
      expect(demoraEmpujePorVencimiento(vence, ahora), isNull);
    });

    test('la pausa del candado (+6 h) queda fuera del tope', () {
      final vence = ahora.add(const Duration(hours: 6));
      expect(demoraEmpujePorVencimiento(vence, ahora), isNull);
    });

    test('un backoff de 5 min sí entra en el tope', () {
      final vence = ahora.add(const Duration(minutes: 5));
      expect(demoraEmpujePorVencimiento(vence, ahora),
          const Duration(minutes: 5, seconds: 1));
    });
  });

  group('A1 · proximoVencimientoReintento (BD)', () {
    setUp(_prepararBd);

    test('sin ops no hay vencimiento', () async {
      expect(
          await LocalDb.instance.proximoVencimientoReintento(null),
          isNull);
    });

    test('una op sin retención no cuenta', () async {
      await LocalDb.instance.queueOp(
        opUuid: 'g41-a1-0000-4000-8000-000000000001',
        tipo: 'editar_cliente',
        payload: {'cliente_id': 1},
      );
      expect(
          await LocalDb.instance.proximoVencimientoReintento(null),
          isNull);
    });

    test('devuelve el vencimiento de la op retenida', () async {
      final retenerHasta =
          isoHabana(ahoraHabana().add(const Duration(seconds: 15)));
      await LocalDb.instance.queueOp(
        opUuid: 'g41-a1-0000-4000-8000-000000000002',
        tipo: 'pago_mensual',
        payload: {'cliente_id': 1},
        retenerHastaIso: retenerHasta,
      );
      final vence =
          await LocalDb.instance.proximoVencimientoReintento(null);
      expect(vence, isNotNull);
      // El instante devuelto es el de la retención (epoch de
      // segundos: tolerancia de 1 s por el truncamiento).
      final esperado = DateTime.parse(retenerHasta);
      expect(
          vence!.millisecondsSinceEpoch,
          closeTo(esperado.millisecondsSinceEpoch, 1000));
    });

    test('con dos vencimientos manda el más próximo', () async {
      await LocalDb.instance.queueOp(
        opUuid: 'g41-a1-0000-4000-8000-000000000003',
        tipo: 'pago_mensual',
        payload: {'cliente_id': 1},
        retenerHastaIso:
            isoHabana(ahoraHabana().add(const Duration(minutes: 4))),
      );
      await LocalDb.instance.queueOp(
        opUuid: 'g41-a1-0000-4000-8000-000000000004',
        tipo: 'pago_mensual',
        payload: {'cliente_id': 2},
        retenerHastaIso:
            isoHabana(ahoraHabana().add(const Duration(seconds: 15))),
      );
      final vence =
          await LocalDb.instance.proximoVencimientoReintento(null);
      expect(vence, isNotNull);
      expect(
          vence!.difference(DateTime.now()).inSeconds,
          lessThan(60));
    });

    test('un vencimiento ya pasado no se devuelve (ya es reclamable)',
        () async {
      await LocalDb.instance.queueOp(
        opUuid: 'g41-a1-0000-4000-8000-000000000005',
        tipo: 'pago_mensual',
        payload: {'cliente_id': 1},
        retenerHastaIso: isoHabana(
            ahoraHabana().subtract(const Duration(minutes: 1))),
      );
      expect(
          await LocalDb.instance.proximoVencimientoReintento(null),
          isNull);
    });
  });

  group('A1 · temporizador del motor (costura)', () {
    tearDown(() {
      SyncEngine.instance.cancelarEmpujeRetencionParaTest();
    });

    test('la acción inyectada dispara al vencer la demora', () {
      fakeAsync((async) {
        var disparos = 0;
        SyncEngine.instance.armarEmpujeRetencionParaTest(
            const Duration(seconds: 16), () => disparos++);
        async.elapse(const Duration(seconds: 15));
        expect(disparos, 0);
        async.elapse(const Duration(seconds: 1));
        expect(disparos, 1);
      });
    });

    test('re-armar coalesce: solo vive el último temporizador', () {
      fakeAsync((async) {
        var disparos = 0;
        SyncEngine.instance.armarEmpujeRetencionParaTest(
            const Duration(seconds: 16), () => disparos += 10);
        SyncEngine.instance.armarEmpujeRetencionParaTest(
            const Duration(seconds: 30), () => disparos += 1);
        async.elapse(const Duration(seconds: 20));
        expect(disparos, 0);
        async.elapse(const Duration(seconds: 10));
        expect(disparos, 1);
      });
    });

    test('cancelarBarridosDiferidos también cancela el de retención',
        () {
      fakeAsync((async) {
        var disparos = 0;
        SyncEngine.instance.armarEmpujeRetencionParaTest(
            const Duration(seconds: 16), () => disparos++);
        SyncEngine.instance.cancelarBarridosDiferidosParaTest();
        async.elapse(const Duration(minutes: 1));
        expect(disparos, 0);
      });
    });
  });

}
