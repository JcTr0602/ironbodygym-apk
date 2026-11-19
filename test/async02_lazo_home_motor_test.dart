/// 1.37 (ASYNC-02, SYNC-01 adjudicado) — el lazo
/// Home↔motor: el motor emitía `idle`, Home recargaba y su
/// carga terminaba en `reemitirEstado()`, que publicaba una
/// foto completa SIN guarda de igualdad: cada re-emisión
/// idéntica disparaba otra carga. Aquí se fija:
/// - la comparación sustantiva de fotos (pura);
/// - que re-emitir sin cambios NO publica en el stream y
///   que un cambio real (una op pendiente nueva, tras
///   vencer la frescura) SÍ publica.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'ironbody.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('fotoSyncSustantivamenteIgual (pura)', () {
    const base = SyncStatus(
      phase: SyncPhase.idle,
      pending: 2,
      fueraCola: 1,
      hayNovedades: false,
      enLinea: true,
      ultimoResumen: 'Sin cambios',
      watermarkMinimo: 10,
      serverSeq: 10,
    );

    test('la misma foto es idéntica', () {
      expect(fotoSyncSustantivamenteIgual(base, base), isTrue);
    });

    test('cambiar solo el sello de cálculo no la hace distinta', () {
      final otra = SyncStatus(
        phase: base.phase,
        pending: base.pending,
        fueraCola: base.fueraCola,
        hayNovedades: base.hayNovedades,
        enLinea: base.enLinea,
        ultimoResumen: base.ultimoResumen,
        watermarkMinimo: base.watermarkMinimo,
        serverSeq: base.serverSeq,
        calculadoEn: DateTime(2030, 1, 1),
      );
      expect(fotoSyncSustantivamenteIgual(base, otra), isTrue);
    });

    test('un pendiente más SÍ es un cambio sustantivo', () {
      final otra = SyncStatus(
        phase: base.phase,
        pending: base.pending + 1,
        fueraCola: base.fueraCola,
        hayNovedades: base.hayNovedades,
        enLinea: base.enLinea,
        ultimoResumen: base.ultimoResumen,
        watermarkMinimo: base.watermarkMinimo,
        serverSeq: base.serverSeq,
      );
      expect(fotoSyncSustantivamenteIgual(base, otra), isFalse);
    });

    test('un cambio de fase SÍ es un cambio sustantivo', () {
      final otra = SyncStatus(
        phase: SyncPhase.uploading,
        pending: base.pending,
        fueraCola: base.fueraCola,
        hayNovedades: base.hayNovedades,
        enLinea: base.enLinea,
        ultimoResumen: base.ultimoResumen,
        watermarkMinimo: base.watermarkMinimo,
        serverSeq: base.serverSeq,
      );
      expect(fotoSyncSustantivamenteIgual(base, otra), isFalse);
    });

    test('perder la línea SÍ es un cambio sustantivo', () {
      final otra = SyncStatus(
        phase: base.phase,
        pending: base.pending,
        fueraCola: base.fueraCola,
        hayNovedades: base.hayNovedades,
        enLinea: false,
        ultimoResumen: base.ultimoResumen,
        watermarkMinimo: base.watermarkMinimo,
        serverSeq: base.serverSeq,
      );
      expect(fotoSyncSustantivamenteIgual(base, otra), isFalse);
    });
  });

  test('reemitir sin cambios no republica; con un pendiente nuevo sí',
      () async {
    await _bdVacia();
    final eventos = <SyncStatus>[];
    final sub = SyncEngine.instance.statusStream.listen(eventos.add);
    addTearDown(sub.cancel);

    // Primera re-emisión: calcula la foto real (la inicial
    // es la constante vacía) — puede publicar una vez.
    await SyncEngine.instance.reemitirEstado();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final trasPrimera = eventos.length;

    // Re-emisiones inmediatas idénticas (el gesto del lazo):
    // la frescura de fotoEstado las sirve sin publicar nada.
    await SyncEngine.instance.reemitirEstado();
    await SyncEngine.instance.reemitirEstado();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(eventos.length, trasPrimera,
        reason: 'ninguna re-emisión idéntica vuelve al stream');

    // Cambio real + frescura vencida: la foto nueva SÍ sale.
    final db = await LocalDb.instance.db;
    await db.insert('ops_queue', {
      'op_uuid': 'op-nueva-async02',
      'tipo': 'pago_mensual',
      'payload': jsonEncode({'cliente_id': 7}),
      'estado': 'pendiente',
      'creada_ts': '2026-11-19T10:00:00.000-04:00',
    });
    await Future<void>.delayed(const Duration(seconds: 4));
    await SyncEngine.instance.reemitirEstado();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(eventos.length, greaterThan(trasPrimera));
    expect(eventos.last.pending, 1);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
