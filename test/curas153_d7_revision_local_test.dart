// 1.53 · Curas adjudicadas del enjambre de sync — D7-2 + D7-1.
//
// D7-2: una op válida creada sin red moría LOCALMENTE a los 25
// intentos (~1 h 45 min de reintentos contra una red caída) y al
// primer intento si el error caía en desconocido/disco. La cura:
// un fallo de transporte SIN contacto con el servidor no quema
// el contador (sin respuesta no es un intento contra la op).
//
// D7-1: la op que moría localmente era invisible para el dueño
// (su incidencias lee solo la tabla remota) y su texto decía
// «El servidor la dejó apartada» aunque nunca salió del
// teléfono. La cura: el texto dice el origen real y la huella
// del dispositivo lleva el conteo de ops en revisión local.
//
// Los tests de «no quema» nacen contra la conducta vieja: con
// la 1.52, 25 bumps de transporte dejaban la op en
// 'necesita_revision' con 25 intentos.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/errores_sync.dart';
import 'package:ironbody_gym/huella_sync.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  LocalDb.nombreArchivoDbForzado = 'test_curas153_d7.db';
  await LocalDb.resetParaTest();
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_curas153_d7.db$suf')).delete();
    } catch (_) {}
  }
  return LocalDb.instance.db;
}

Future<void> _sembrarOp(Database db, String uuid,
    {String estado = 'pendiente', int intentos = 0}) async {
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': '{}',
    'estado': estado,
    'intentos': intentos,
    'creada_ts': '2026-12-21T06:00:00.000-05:00',
  });
}

Future<Map<String, Object?>> _fila(Database db, String uuid) async {
  final rows = await db.query('ops_queue',
      where: 'op_uuid=?', whereArgs: [uuid]);
  return rows.single;
}

void main() {
  group('D7-2 · falloSinContactoServidor (puro)', () {
    test('sin respuesta HTTP + código de transporte = sin contacto', () {
      final socket = clasificarError(
          Exception('SocketException: Failed host lookup: x'));
      expect(socket.codigo, 'sin_conexion');
      expect(falloSinContactoServidor(socket), isTrue);
      final timeout = clasificarError(Exception('timeout de red'));
      expect(timeout.codigo, 'tiempo_agotado');
      expect(falloSinContactoServidor(timeout), isTrue);
    });

    test('con respuesta HTTP siempre hubo contacto', () {
      final e500 = clasificarError('HTTP 500', httpStatus: 500);
      expect(falloSinContactoServidor(e500, httpStatus: 500), isFalse);
      final e408 = clasificarError('HTTP 408', httpStatus: 408);
      expect(e408.codigo, 'tiempo_agotado');
      expect(falloSinContactoServidor(e408, httpStatus: 408), isFalse,
          reason: 'un 408 es una RESPUESTA: la op sí fue juzgada');
    });

    test('lo que no es transporte no es «sin contacto»', () {
      final lock = clasificarError(Exception('database is locked'));
      expect(lock.codigo, 'bd_bloqueada');
      expect(falloSinContactoServidor(lock), isFalse);
      final val = clasificarError('el valor invalid para el campo');
      expect(falloSinContactoServidor(val), isFalse);
      final disco = clasificarError(Exception('no space left on device'));
      expect(falloSinContactoServidor(disco), isFalse);
    });
  });

  group('D7-2 · bumpOp no quema intentos sin contacto', () {
    test('30 fallos de transporte: la op sigue viva y con 0 intentos',
        () async {
      final db = await _abrirDbVacia();
      await _sembrarOp(db, 'op-sin-red');
      for (var i = 0; i < 30; i++) {
        await LocalDb.instance.bumpOp('op-sin-red',
            Exception('SocketException: Failed host lookup: x'));
      }
      final f = await _fila(db, 'op-sin-red');
      expect(f['estado'], 'error',
          reason: 'con la conducta vieja el bump 25 la mandaba '
              'a necesita_revision (muerte local)');
      expect(f['intentos'], 0,
          reason: 'sin respuesta del servidor no hay intento '
              'contra la op');
      expect(f['proximo_reintento'], isNotNull,
          reason: 'queda reintentable con backoff, no muerta');
      expect(f['codigo_error'], 'sin_conexion');
    });

    test('el timeout sin respuesta tampoco quema', () async {
      final db = await _abrirDbVacia();
      await _sembrarOp(db, 'op-timeout');
      for (var i = 0; i < 3; i++) {
        await LocalDb.instance
            .bumpOp('op-timeout', Exception('timeout de red'));
      }
      final f = await _fila(db, 'op-timeout');
      expect(f['intentos'], 0);
      expect(f['estado'], 'error');
    });

    test('con contacto el contador avanza y la muerte llega a los 25',
        () async {
      final db = await _abrirDbVacia();
      await _sembrarOp(db, 'op-500');
      for (var i = 0; i < 24; i++) {
        await LocalDb.instance
            .bumpOp('op-500', 'HTTP 500', httpStatus: 500);
      }
      var f = await _fila(db, 'op-500');
      expect(f['intentos'], 24);
      expect(f['estado'], 'error');
      await LocalDb.instance.bumpOp('op-500', 'HTTP 500', httpStatus: 500);
      f = await _fila(db, 'op-500');
      expect(f['intentos'], 25);
      expect(f['estado'], 'necesita_revision',
          reason: 'el servidor SÍ respondió 25 veces: la '
              'política de intentos se mantiene con contacto');
    });

    test('mezcla: lo quemado con contacto no lo deshace la red caída',
        () async {
      final db = await _abrirDbVacia();
      await _sembrarOp(db, 'op-mixta');
      await LocalDb.instance.bumpOp('op-mixta', 'HTTP 503', httpStatus: 503);
      for (var i = 0; i < 30; i++) {
        await LocalDb.instance.bumpOp('op-mixta',
            Exception('SocketException: Connection reset by peer'));
      }
      final f = await _fila(db, 'op-mixta');
      expect(f['intentos'], 1,
          reason: 'solo contó el intento que el servidor juzgó');
      expect(f['estado'], 'error');
    });
  });

  group('D7-1 · explicacionOp dice el origen real', () {
    test('en revisión sin veredicto: no fue el servidor', () {
      final e = explicacionOp(
        estado: 'necesita_revision',
        error: 'HTTP 500',
        codigoError: 'servidor_caido',
        esDueno: false,
        sinVeredictoServidor: true,
      );
      expect(e.motivo, contains('este teléfono'));
      expect(e.motivo, isNot(contains('El servidor la dejó apartada')));
      expect(e.accion, contains('reintentarla'));
    });

    test('en revisión CON veredicto: el texto de siempre', () {
      final e = explicacionOp(
        estado: 'necesita_revision',
        error: 'HTTP 500',
        codigoError: 'servidor_caido',
        esDueno: false,
        sinVeredictoServidor: false,
      );
      expect(e.motivo, 'El servidor la dejó apartada para revisión.');
    });

    test('sin el dato (default) el texto no cambia', () {
      final e = explicacionOp(
        estado: 'necesita_revision',
        error: 'HTTP 500',
        codigoError: 'servidor_caido',
      );
      expect(e.motivo, 'El servidor la dejó apartada para revisión.');
    });
  });

  group('D7-1 · conteo de revisión local y huella', () {
    test('contarOpsEnRevisionLocal solo cuenta las sin veredicto',
        () async {
      final db = await _abrirDbVacia();
      await _sembrarOp(db, 'op-rev-local', estado: 'necesita_revision');
      await _sembrarOp(db, 'op-rev-servidor', estado: 'necesita_revision');
      await db.rawUpdate(
          "UPDATE ops_queue SET resultado_servidor = '{}' "
          "WHERE op_uuid = 'op-rev-servidor'");
      await _sembrarOp(db, 'op-error', estado: 'error');
      expect(await LocalDb.instance.contarOpsEnRevisionLocal(), 1);
    });

    test('la huella emitida lleva el conteo bajo su clave', () async {
      final db = await _abrirDbVacia();
      await _sembrarOp(db, 'op-rev-huella', estado: 'necesita_revision');
      Map<String, dynamic>? cuerpo;
      final huella = HuellaSync(transporte: (u, h, body) async {
        cuerpo = Map<String, dynamic>.from(jsonDecode(body) as Map);
        return 201;
      });
      final ok = await huella.registrarCierre(
        userId: '844eceac-767d-4294-8301-527b19e5a516',
        deviceTag: 'apk-test-curas153',
        corridaId: 'corrida-curas153',
        tipo: 'completa',
        origen: 'manual',
        estado: 'completa',
        subidos: 0,
        bajados: 0,
        serverSeq: 1,
        watermarkMin: 1,
        rol: 'entrenador',
        versionApp: '1.53.0+115',
        ahoraEpoch: 1794500000,
        obtenerConteos: () async => {'clientes': 200},
      );
      expect(ok, isTrue);
      final conteos = cuerpo!['conteos'] as Map<String, dynamic>;
      expect(conteos['clientes'], 200);
      expect(conteos[claveConteoRevisionLocal], 1,
          reason: 'el dueño ve la op muerta local sin abrir '
              'el teléfono del entrenador');
    });
  });
}
