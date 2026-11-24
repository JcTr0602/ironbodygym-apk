/// Tests 1.39 (Argón GSYNC-TOTAL GS-10) — la frase de
/// estado no miente y la hora de frescura es la de la
/// bajada real.
///
/// Pata 2: SyncStatus.frase devolvía «Todo guardado y
/// sincronizado» con pending == 0 y en línea sin consultar
/// el trabajo fuera de cola ni el sin-verificar —
/// contradiciendo el propio doc de la clase. Con 2 fotos
/// en error y 1 op en revisión, la frase mentía.
///
/// Pata 1: la frescura corta de Home salía de
/// ultimoSincronizado (solo lo escribe el push limpio):
/// un teléfono que solo baja enseñaba una hora vieja o
/// «sin sincronizar» con el espejo fresco. La foto ahora
/// lleva ultimaBajada (el criterio único de
/// ultimaBajadaReal: sync completa buena o pull limpio,
/// la más reciente) y Home la consume.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GS-10 pata 2 · SyncStatus.frase', () {
    test('con trabajo fuera de cola NO dice sincronizado',
        () {
      const s = SyncStatus(
          enLinea: true, pending: 0, hayNovedades: false,
          fueraCola: 3);
      expect(s.frase, '3 por atender fuera de la cola');
    });

    test('con el conteo fuera de cola sin leer, sin '
        'verificar', () {
      const s = SyncStatus(
          enLinea: true, pending: 0, hayNovedades: false,
          fueraColaSinLeer: true);
      expect(s.frase, 'Sincronización sin verificar');
    });

    test('con las novedades sin verificar solo afirma lo '
        'local', () {
      const s = SyncStatus(enLinea: true, pending: 0);
      expect(s.hayNovedades, isNull);
      expect(s.frase, 'Todo guardado en este teléfono');
    });

    test('control: todo limpio y verificado sí dice '
        'sincronizado', () {
      const s = SyncStatus(
          enLinea: true, pending: 0, hayNovedades: false);
      expect(s.frase, 'Todo guardado y sincronizado');
    });

    test('control: el aviso persistido sigue mandando',
        () {
      const s = SyncStatus(
          enLinea: true,
          pending: 0,
          hayNovedades: false,
          fueraCola: 3,
          avisoSyncCorto: 'La bajada falló');
      expect(s.frase, 'La bajada falló');
    });
  });

  test('GS-10 pata 1 · la foto lleva la última bajada '
      'real aunque nunca hubo push limpio', () async {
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
    final db = await LocalDb.instance.db;

    // Solo pulls limpios: ultimo_pull_ts reciente y NI
    // ultimo_sincronizado NI last_sync_ok.
    final pullTs = isoHabana(ahoraHabana());
    await LocalDb.instance.setMeta('ultimo_pull_ts', pullTs);

    final foto = await SyncEngine.instance.fotoEstado();
    expect(foto.ultimoSincronizado, isNull,
        reason: 'sin push limpio no hay ack de subida');
    expect(foto.ultimaBajada, isNotNull,
        reason: 'pero la bajada real sí ocurrió y la foto '
            'la lleva: Home ya no dice «sin sincronizar»');
    expect(foto.ultimaBajada!.toIso8601String(),
        DateTime.parse(pullTs).toIso8601String());
    expect(db, isNotNull);
  });
}
