/// SYNC-1 B-06 (auditoría Neon 4, CONFIRMADA en sus 3
/// patas): indicadores que mienten.
///  · Pata 1: el titular del Centro sumaba lo rutinario
///    fuera de la cola («Faltan N por subir») pero el
///    color no: con solo rutinario pendiente la tarjeta
///    salía con el check VERDE de «al día». Ahora
///    fueraColaRutinarios pinta ámbar (y el verde implícito
///    lo exige en 0).
///  · Pata 2: _construirFoto pagaba un lookup DNS (hasta
///    5 s) en CADA emisión para decidir enLinea. Ahora la
///    foto usa la evidencia de la última petición real del
///    motor (_reqAuth la alimenta) y el lookup solo se paga
///    una vez por sesión, memoizado.
///  · Pata 3: `presupuesto_agotado` (parada por
///    presupuesto, no un fallo) se pintaba como error rojo
///    vía avisoPersistidoManda. La foto ahora lleva el
///    CÓDIGO (SyncStatus.avisoSyncCodigo) y el Centro lo
///    trata como ámbar: ni manda como error ni el titular
///    dice «falló».
///
/// Cobertura: conductual de la pata 3 en el motor (la foto
/// lleva el código persistido, con control de otro código)
/// + contratos de fuente de las tres patas (el veredicto
/// de color vive inline en el build de la tarjeta privada
/// del Centro: montar su árbol entero para tres booleanos
/// es desproporcionado; la casa prueba así las piezas
/// hermanas GD-01/GD-02 sobre las funciones puras).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    final f = File('$dir/ironbody.db$suf');
    if (await f.exists()) await f.delete();
  }
  await LocalDb.resetParaTest();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('B-06 · pata 3 conductual (la foto lleva el código)',
      () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      // Sin sesión y sin red: fotoEstado solo lee la BD y
      // las metas (la línea sale del lookup único, acotado
      // a 5 s). Poner sesión contra un cliente HTTP falso
      // envenena el test con el AuthRetryableFetchException
      // de gotrue (lección A-01) sin aportar nada aquí.
      await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        publishableKey: 'dummy',
        authOptions:
            const FlutterAuthClientOptions(autoRefreshToken: false),
      );
    });

    setUp(() async {
      await _bdVacia();
      SyncEngine.instance.cancelarBarridosDiferidosParaTest();
    });

    test('presupuesto_agotado: la foto lleva el código '
        'junto al aviso', () async {
      final db = LocalDb.instance;
      await db.setMeta('last_sync_error', 'presupuesto_agotado');
      await db.setMeta('last_sync_error_pierna', 'ciclo');
      await db.setMeta(
          'last_sync_error_ts', '2026-11-28T10:00:00-05:00');
      final st = await SyncEngine.instance.fotoEstado();
      expect(st.avisoSyncCodigo, 'presupuesto_agotado',
          reason: 'sin el código en la foto, el Centro no '
              'puede distinguir la parada del fallo');
      // La frase corta se compone por pierna desde la 1.33
      // (textoCortoErrorCorrida); lo que B-06 cambia es que
      // el código la acompañe para poder especializarla.
      expect(st.avisoSyncCorto, isNotNull);
      expect(st.avisoSyncCorto, isNotEmpty);
    });

    test('control: otro código viaja igual (sin_conexion)',
        () async {
      final db = LocalDb.instance;
      await db.setMeta('last_sync_error', 'sin_conexion');
      await db.setMeta('last_sync_error_pierna', 'bajada');
      await db.setMeta(
          'last_sync_error_ts', '2026-11-28T10:00:00-05:00');
      // La foto se cachea 3 s: se espera a que venza la de
      // la siembra anterior si el motor la conserva.
      SyncStatus? st;
      for (var i = 0; i < 12; i++) {
        st = await SyncEngine.instance.fotoEstado();
        if (st.avisoSyncCodigo == 'sin_conexion') break;
        await Future<void>.delayed(
            const Duration(milliseconds: 500));
      }
      expect(st?.avisoSyncCodigo, 'sin_conexion');
    });
  });

  group('B-06 · contratos de fuente', () {
    final sync = File('lib/sync.dart').readAsStringSync();
    final centro =
        File('lib/ui/centro_sync.dart').readAsStringSync();

    test('pata 1: el ámbar del Centro incluye lo rutinario '
        'fuera de la cola', () {
      final i = centro.indexOf('final enAmbar =');
      expect(i, isNonNegative);
      final cuerpo = centro.substring(i, i + 1500);
      expect(cuerpo, contains('st.fueraColaRutinarios > 0'),
          reason: 'el titular suma lo rutinario pero el '
              'color no: volvió el check verde mentiroso');
    });

    test('pata 2: la foto ya no paga el lookup por emisión '
        'y _reqAuth alimenta la memo', () {
      final i = sync.indexOf('Future<SyncStatus?> _construirFoto');
      final cuerpo = sync.substring(i, i + 9000);
      expect(cuerpo, contains('enLinea = await _enLineaParaFoto();'));
      expect(cuerpo, isNot(contains('enLinea = await _hayInternet();')),
          reason: 'cada emisión vuelve a pagar el DNS');
      expect(sync, contains('Future<bool?> _enLineaParaFoto()'));
      // _reqAuth (el wrapper) anota la evidencia.
      // G-INT-09 re-ancla esta pata: la anotación pasa
      // por _anotarEnLinea (con su marca de tiempo para
      // el TTL) y el corte solo lo declara una excepción
      // de transporte — ya no vale «e is SessionExpired»
      // como valor del memo ante CUALQUIER excepción.
      final j = sync.indexOf('Future<http.Response> _reqAuth(');
      final req = sync.substring(j, j + 800);
      expect(req, contains('_anotarEnLinea(true)'));
      expect(req, contains('e is SessionExpired'));
      expect(req, contains('esExcepcionDeTransporte(e)'));
      expect(req, contains('_anotarEnLinea(false)'));
    });

    test('pata 3: SyncStatus lleva el código y el Centro '
        'lo excluye del error y lo suma al ámbar', () {
      expect(sync, contains('final String? avisoSyncCodigo;'));
      expect(sync, contains('avisoSyncCodigo: avisoCodigoObs'));
      final i = centro.indexOf('final avisoPresupuesto =');
      expect(i, isNonNegative);
      final cuerpo = centro.substring(i, i + 2600);
      expect(cuerpo, contains("st.avisoSyncCodigo == 'presupuesto_agotado'"));
      final manda = centro.indexOf('final avisoPersistidoManda =');
      expect(
          centro.substring(manda, manda + 400),
          contains('!avisoPresupuesto'),
          reason: 'la parada por presupuesto vuelve a '
              'mandar como error persistido');
      final ambar = centro.indexOf('final enAmbar =');
      expect(centro.substring(ambar, ambar + 1500),
          contains('avisoPresupuesto ||'));
    });
  });
}
