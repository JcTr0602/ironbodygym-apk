/// Tests 1.39 (Argón GSYNC-TOTAL GS-08) — ni el portal
/// cautivo ni un lock de milisegundos mandan un cobro a
/// revisión.
///
/// Pata 1 (clasificación): la rama 6b («invalid» por texto)
/// corría ANTES del bloque por código HTTP y la rama 6 de
/// red no conocía httpexception/tlsexception/
/// formatexception: un HttpException «Invalid …» del Wi-Fi
/// cautivo caía en validación → bumpOp → necesita_revision
/// al primer intento; y un 429/5xx con «invalid» en el
/// cuerpo, igual. Ahora: el transporte con nombre propio
/// es red, y 429/5xx se juzgan por código antes del texto.
///
/// Pata 2 (bumpOp): solo transitorio y auth eran
/// reintentables; bd_bloqueada (SQLITE_BUSY / database is
/// locked, tipo local) saltaba a necesita_revision al
/// PRIMER intento y _bumpConReversion deshacía el reflejo
/// optimista del cobro. Ahora es reintentable con backoff
/// y el mismo tope que el transitorio. El resto de
/// `local` (disco lleno, BD corrupta) sigue sin serlo.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/errores_sync.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _preparar() async {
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
  return LocalDb.instance.db;
}

Future<void> _sembrarOp(Database db, String uuid) async {
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': '{"cliente_id": 1}',
    'estado': 'pendiente',
    'intentos': 0,
    'creada_ts': '2026-11-24T08:00:00-04:00',
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GS-08 pata 1 · clasificación', () {
    test('HttpException «Invalid …» del portal cautivo es '
        'red, no validación', () {
      final ec = clasificarError(
          HttpException('Invalid request while captive'));
      expect(ec.tipo, TipoErrorSync.transitorio,
          reason: 'sin el patrón httpexception, el texto '
              '«invalid» lo mandaba a validación');
      expect(ec.codigo, 'sin_conexion');
    });

    test('TlsException y FormatException son red', () {
      expect(
          clasificarError(Exception(
                  'TlsException: invalid handshake'))
              .tipo,
          TipoErrorSync.transitorio);
      expect(
          clasificarError(Exception(
                  'FormatException: invalid port'))
              .codigo,
          'sin_conexion');
    });

    test('un 500 con «invalid» en el cuerpo es servidor '
        'caído, no validación', () {
      final ec = clasificarError('{"message":"invalid input"}',
          httpStatus: 500);
      expect(ec.codigo, 'servidor_caido');
      expect(ec.tipo, TipoErrorSync.transitorio);
    });

    test('un 429 con «invalid» en el cuerpo es servidor '
        'ocupado', () {
      final ec = clasificarError('{"message":"invalid"}',
          httpStatus: 429);
      expect(ec.codigo, 'servidor_ocupado');
    });

    test('control: el texto de validación real sigue '
        'clasificando validación', () {
      final ec =
          clasificarError('el valor invalid para el campo');
      expect(ec.codigo, 'validacion_negocio');
      expect(ec.tipo, TipoErrorSync.validacion);
    });
  });

  group('GS-08 pata 2 · bumpOp', () {
    test('bd_bloqueada al primer intento: error con '
        'backoff, NO necesita_revision', () async {
      final db = await _preparar();
      await _sembrarOp(db, 'op-gs08-lock');

      final codigo = await LocalDb.instance.bumpOp(
          'op-gs08-lock', Exception('database is locked'));
      expect(codigo, 'bd_bloqueada');

      final filas = await db.query('ops_queue',
          columns: ['estado', 'intentos', 'proximo_reintento'],
          where: 'op_uuid = ?',
          whereArgs: ['op-gs08-lock']);
      expect(filas.single['estado'], 'error',
          reason: 'un lock de milisegundos no es motivo de '
              'revisión humana');
      expect(filas.single['intentos'], 1);
      expect(filas.single['proximo_reintento'], isNotNull,
          reason: 'reintentable CON backoff, como un '
              'transitorio');
    });

    test('control: una validación real sí va a revisión '
        'al primer intento', () async {
      final db = await _preparar();
      await _sembrarOp(db, 'op-gs08-val');

      await LocalDb.instance.bumpOp(
          'op-gs08-val', Exception('el valor invalid'));
      expect(await LocalDb.instance.estadoOp('op-gs08-val'),
          'necesita_revision');
    });

    test('control: disco lleno (local, no bd_bloqueada) '
        'sigue yendo a revisión al primer intento', () async {
      final db = await _preparar();
      await _sembrarOp(db, 'op-gs08-disco');

      await LocalDb.instance.bumpOp(
          'op-gs08-disco', Exception('no space left on device'));
      expect(await LocalDb.instance.estadoOp('op-gs08-disco'),
          'necesita_revision',
          reason: 'esperar no cura un disco lleno: la '
              'pata es solo bd_bloqueada');
    });
  });
}
