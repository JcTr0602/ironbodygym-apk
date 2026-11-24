/// Tests 1.39 (Argón GSYNC-TOTAL GS-04) — la autocura de
/// vinculaciones no resucita fotos decididas, y la foto de
/// suplemento no se da por subida sin confirmación.
///
/// Pata 1: `reencolarVinculacionesPerdidas` re-encolaba toda
/// 'completada' cuyo espejo no enlazara foto, sin distinguir
/// «enlace perdido» (el caso SP-01) de «foto borrada desde
/// otro teléfono» (el servidor quitó el enlace a propósito):
/// la foto borrada resucitaba en el espejo del teléfono que
/// la subió, en bucle, y su fila era impurgable. La guarda:
/// op de vinculación determinista ya aplicada/enviada, o un
/// eliminar_foto posterior del mismo cliente.
///
/// Pata 2: `hayFotoPendienteDeSuplemento` solo miraba
/// fotos_cola: la fila completa con la vinculación local
/// antes de que el servidor confirme la op foto_suplemento,
/// así que una op muerta dejaba la foto «subida» en este
/// teléfono e invisible en todos los demás.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos_cola.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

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

String _opDeterminista(String opUuid, String tipo) => const Uuid().v5(
    '6ba7b811-9dad-11d1-80b4-00c04fd430c8', 'foto:$opUuid:$tipo');

Future<void> _sembrarClienteSinFoto(Database db, int id) async {
  await db.insert('clientes', {
    'id': id,
    'data': jsonEncode({'nombre': 'Cliente $id'}),
    'sync_seq': 1,
  });
}

Future<void> _sembrarDisplayCompletada(
  Database db, {
  required String opUuid,
  required int clienteId,
  required String creadoEn,
}) async {
  await db.insert('fotos_cola', {
    'op_uuid': opUuid,
    'tipo': 'display',
    'cliente_id': clienteId,
    'ruta_local': '/tmp/$opUuid-display.webp',
    'estado': 'completada',
    'intentos': 1,
    'creado_en': creadoEn,
    'actualizado_en': creadoEn,
    'storage_path': 'clientes/$clienteId/${opUuid}_display.webp',
  });
}

Future<void> _sembrarOp(Database db,
    {required String uuid,
    required String tipo,
    required String estado,
    required String creadaTs,
    Map<String, dynamic> payload = const {}}) async {
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': tipo,
    'payload': jsonEncode(payload),
    'estado': estado,
    'creada_ts': creadaTs,
  });
}

Future<String?> _estadoDisplay(Database db, String opUuid) async {
  final filas = await db.query('fotos_cola',
      columns: ['estado'],
      where: 'op_uuid = ? AND tipo = ?',
      whereArgs: [opUuid, 'display']);
  return filas.isEmpty ? null : filas.first['estado'] as String?;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  setUpAll(() async {
    docs = await Directory.systemTemp.createTemp('gs04_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
  });

  tearDownAll(() async {
    try {
      await docs.delete(recursive: true);
    } catch (_) {}
  });

  test('GS-04: foto cuya op de vinculación ya se APLICÓ no se '
      'resucita aunque el espejo ya no enlace (borrado remoto)',
      () async {
    final db = await _preparar();
    await _sembrarClienteSinFoto(db, 300);
    final t = isoHabana(ahoraHabana());
    await _sembrarDisplayCompletada(db,
        opUuid: 'op-borrada', clienteId: 300, creadoEn: t);
    // La vinculación SÍ llegó al servidor en su día.
    await _sembrarOp(db,
        uuid: _opDeterminista('op-borrada', 'display'),
        tipo: 'foto',
        estado: 'aplicada',
        creadaTs: t,
        payload: {'cliente_id': 300, 'foto_uuid': 'op-borrada'});

    final n = await FotosColaService.instance
        .reencolarVinculacionesPerdidas();
    expect(n, 0,
        reason: 'el espejo sin enlace es la verdad tras el '
            'borrado: rescatarla la resucita en bucle');
    expect(await _estadoDisplay(db, 'op-borrada'), 'completada');
  });

  test('GS-04: un eliminar_foto POSTERIOR a la vinculación '
      'también cierra la puerta al rescate', () async {
    final db = await _preparar();
    await _sembrarClienteSinFoto(db, 301);
    final t0 = isoHabana(
        ahoraHabana().subtract(const Duration(hours: 2)));
    final t1 = isoHabana(
        ahoraHabana().subtract(const Duration(hours: 1)));
    await _sembrarDisplayCompletada(db,
        opUuid: 'op-borrada-2', clienteId: 301, creadoEn: t0);
    await _sembrarOp(db,
        uuid: _opDeterminista('op-borrada-2', 'display'),
        tipo: 'foto',
        estado: 'pendiente',
        creadaTs: t0,
        payload: {'cliente_id': 301, 'foto_uuid': 'op-borrada-2'});
    await _sembrarOp(db,
        uuid: 'op-del-301',
        tipo: 'eliminar_foto',
        estado: 'aplicada',
        creadaTs: t1,
        payload: {'cliente_id': 301});

    final n = await FotosColaService.instance
        .reencolarVinculacionesPerdidas();
    expect(n, 0);
    expect(await _estadoDisplay(db, 'op-borrada-2'), 'completada');
  });

  test('GS-04: el enlace perdido legítimo (sin op aplicada ni '
      'borrado posterior) SÍ se sigue rescatando', () async {
    final db = await _preparar();
    await _sembrarClienteSinFoto(db, 302);
    final t0 = isoHabana(
        ahoraHabana().subtract(const Duration(hours: 2)));
    final tAntes = isoHabana(
        ahoraHabana().subtract(const Duration(hours: 3)));
    await _sembrarDisplayCompletada(db,
        opUuid: 'op-perdida-real', clienteId: 302, creadoEn: t0);
    // Un eliminar_foto VIEJO (anterior a esta foto) no bloquea:
    // el cliente borró una foto anterior y luego subió esta.
    await _sembrarOp(db,
        uuid: 'op-del-vieja-302',
        tipo: 'eliminar_foto',
        estado: 'aplicada',
        creadaTs: tAntes,
        payload: {'cliente_id': 302});
    await _sembrarOp(db,
        uuid: _opDeterminista('op-perdida-real', 'display'),
        tipo: 'foto',
        estado: 'pendiente',
        creadaTs: t0,
        payload: {'cliente_id': 302, 'foto_uuid': 'op-perdida-real'});

    final n = await FotosColaService.instance
        .reencolarVinculacionesPerdidas();
    expect(n, 1,
        reason: 'la red SP-01 sigue curando el enlace perdido '
            'de verdad');
    expect(await _estadoDisplay(db, 'op-perdida-real'), 'pendiente');
  });

  test('GS-04 pata 2: op foto_suplemento viva cuenta como '
      'pendiente aunque la fila de la cola ya completó',
      () async {
    final db = await _preparar();
    await db.insert('suplementos', {
      'id': 55,
      'data': jsonEncode({'nombre': 'Proteína'}),
      'sync_seq': 1,
    });
    final t = isoHabana(ahoraHabana());
    await _sembrarOp(db,
        uuid: _opDeterminista('op-sup-55', 'display'),
        tipo: 'foto_suplemento',
        estado: 'pendiente',
        creadaTs: t,
        payload: {'suplemento_id': 55, 'foto_uuid': 'op-sup-55'});

    expect(
        await FotosColaService.instance
            .hayFotoPendienteDeSuplemento(55),
        isTrue,
        reason: 'el enlace aún no lo confirma el servidor');

    // Al aplicarse la op, deja de contar como pendiente.
    await db.update('ops_queue', {'estado': 'aplicada'},
        where: 'op_uuid = ?',
        whereArgs: [_opDeterminista('op-sup-55', 'display')]);
    expect(
        await FotosColaService.instance
            .hayFotoPendienteDeSuplemento(55),
        isFalse);
  });
}
