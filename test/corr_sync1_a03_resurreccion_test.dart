/// SYNC-1 A-03 (auditoría Neon 4, CONFIRMADA): bucle infinito
/// de resurrección de ops 'foto' rechazadas.
///
/// El ciclo: el servidor rechaza la op de vinculación
/// ('rechazada'/'necesita_revision') → la autocura SP-01 ve la
/// foto 'completada' sin enlace en el espejo y la re-encola →
/// al vincular, el insert con ConflictAlgorithm.replace pisa
/// el estado terminal y la op vuelve a 'pendiente' → el
/// servidor la rechaza otra vez → la autocura la rescata otra
/// vez… Sin fin, con su tráfico y sus reintentos por ciclo.
///
/// Qué se prueba (arnés de fase135_sp01: BD pura + _hayRed
/// falso, sin red real):
///  1. Autocura con op 'rechazada': la foto NO se re-encola
///     (el rechazo es desenlace cerrado) y la op conserva su
///     estado terminal.
///  2. Control: con la op en 'pendiente' (sin desenlace), la
///     autocura SÍ rescata — el arreglo no mata SP-01.
///  3. Vinculación directa con op 'necesita_revision':
///     procesarCola completa la fila SIN vincular y SIN tocar
///     la op (no la resucita a 'pendiente' ni escribe el
///     enlace en el espejo).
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

// --- Red falsa para _hayRed (solo se usa statusCode de un HEAD) ---

class _RespRedOk extends Fake implements HttpClientResponse {
  @override
  int get statusCode => 200;
}

class _ReqRedOk extends Fake implements HttpClientRequest {
  @override
  Future<HttpClientResponse> close() async => _RespRedOk();
}

class _ClienteRedOk extends Fake implements HttpClient {
  @override
  set connectionTimeout(Duration? _) {}

  @override
  Future<HttpClientRequest> headUrl(Uri url) async => _ReqRedOk();

  @override
  void close({bool force = false}) {}
}

class _OverridesRedOk extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _ClienteRedOk();
}

// --- Arnés (el de fase135_sp01_vinculacion_test) ---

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

String _determinista(String opUuid) => const Uuid().v5(
    '6ba7b811-9dad-11d1-80b4-00c04fd430c8', 'foto:$opUuid:display');

Future<void> _sembrarDisplay(
  Database db,
  Directory dir, {
  required String opUuid,
  required int clienteId,
  required String creadoEn,
  String estado = 'pendiente',
}) async {
  final archivo = File('${dir.path}/$opUuid-display.webp');
  await archivo.writeAsBytes(List.filled(1024, 7));
  await db.insert('fotos_cola', {
    'op_uuid': opUuid,
    'tipo': 'display',
    'cliente_id': clienteId,
    'ruta_local': archivo.path,
    'estado': estado,
    'intentos': 0,
    'creado_en': creadoEn,
    'actualizado_en': creadoEn,
    'storage_path': 'clientes/$clienteId/${opUuid}_display.webp',
  });
}

/// Siembra la op determinista de vinculación en el estado
/// dado, como la dejaría el barrido tras el veredicto del
/// servidor.
Future<void> _sembrarOpDeterminista(
  Database db, {
  required String opUuid,
  required int clienteId,
  required String estadoOp,
}) async {
  await db.insert('ops_queue', {
    'op_uuid': _determinista(opUuid),
    'tipo': 'foto',
    'payload': jsonEncode({
      'storage_path': 'clientes/$clienteId/${opUuid}_display.webp',
      'cliente_id': clienteId,
      'foto_uuid': opUuid,
    }),
    'estado': estadoOp,
    'creada_ts': isoHabana(ahoraHabana()),
  });
}

Future<Map<String, dynamic>> _filaDisplay(Database db, String opUuid) async {
  final filas = await db.query('fotos_cola',
      where: 'op_uuid = ? AND tipo = ?', whereArgs: [opUuid, 'display']);
  return filas.first;
}

Future<String?> _estadoOpDeterminista(Database db, String opUuid) async {
  final filas = await db.query('ops_queue',
      columns: ['estado'],
      where: 'op_uuid = ?',
      whereArgs: [_determinista(opUuid)]);
  return filas.isEmpty ? null : filas.first['estado'] as String?;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  setUpAll(() async {
    docs = await Directory.systemTemp.createTemp('a03_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    HttpOverrides.global = _OverridesRedOk();
  });

  tearDownAll(() async {
    HttpOverrides.global = null;
    try {
      await docs.delete(recursive: true);
    } catch (_) {}
  });

  test('A-03 autocura: con la op RECHAZADA la foto no se '
      're-encola y la op conserva su estado terminal', () async {
    final db = await _preparar();
    await db.insert('clientes', {
      'id': 240,
      'data': jsonEncode({'nombre': 'Claudia Toledo Jimenez'}),
      'sync_seq': 1,
    });
    await _sembrarDisplay(db, docs,
        opUuid: 'op-rechazada',
        clienteId: 240,
        creadoEn: isoHabana(ahoraHabana()),
        estado: 'completada');
    await _sembrarOpDeterminista(db,
        opUuid: 'op-rechazada', clienteId: 240, estadoOp: 'rechazada');

    final rescatadas = await FotosColaService.instance
        .reencolarVinculacionesPerdidas();
    expect(rescatadas, 0,
        reason: 'el rechazo del servidor es desenlace cerrado: '
            'rescatarla re-enciende el bucle de resurrección');

    final fila = await _filaDisplay(db, 'op-rechazada');
    expect(fila['estado'], 'completada');
    expect(await _estadoOpDeterminista(db, 'op-rechazada'), 'rechazada',
        reason: 'la op terminal no se toca');
  });

  test('A-03 control: con la op en pendiente (sin desenlace) '
      'la autocura SP-01 sigue rescatando', () async {
    final db = await _preparar();
    await db.insert('clientes', {
      'id': 240,
      'data': jsonEncode({'nombre': 'Claudia Toledo Jimenez'}),
      'sync_seq': 1,
    });
    await _sembrarDisplay(db, docs,
        opUuid: 'op-viva',
        clienteId: 240,
        creadoEn: isoHabana(ahoraHabana()),
        estado: 'completada');
    await _sembrarOpDeterminista(db,
        opUuid: 'op-viva', clienteId: 240, estadoOp: 'pendiente');

    final rescatadas = await FotosColaService.instance
        .reencolarVinculacionesPerdidas();
    expect(rescatadas, 1,
        reason: 'sin desenlace terminal, el rescate legítimo '
            'de SP-01 sigue vivo');

    final fila = await _filaDisplay(db, 'op-viva');
    expect(fila['estado'], 'pendiente');
  });

  test('A-03 vinculación: con la op en NECESITA_REVISION, '
      'procesarCola completa sin vincular y sin resucitarla',
      () async {
    final db = await _preparar();
    await db.insert('clientes', {
      'id': 240,
      'data': jsonEncode({'nombre': 'Claudia Toledo Jimenez'}),
      'sync_seq': 1,
    });
    await _sembrarDisplay(db, docs,
        opUuid: 'op-revision',
        clienteId: 240,
        creadoEn: isoHabana(ahoraHabana()),
        estado: 'pendiente');
    await _sembrarOpDeterminista(db,
        opUuid: 'op-revision',
        clienteId: 240,
        estadoOp: 'necesita_revision');

    await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));

    expect(await _estadoOpDeterminista(db, 'op-revision'),
        'necesita_revision',
        reason: 'el insert con replace la resucitaba a '
            'pendiente: la op en revisión espera decisión '
            'humana, no reintentos');
    final espejo = await db.query('clientes',
        columns: ['data'], where: 'id = ?', whereArgs: [240]);
    final data =
        jsonDecode(espejo.first['data'] as String) as Map<String, dynamic>;
    expect(data['foto_uuid'], isNull,
        reason: 'el espejo no gana un enlace que el servidor '
            'tiene en revisión');
    final fila = await _filaDisplay(db, 'op-revision');
    expect(fila['estado'], 'completada',
        reason: 'la fila cierra como superada: la subida fue '
            'real y el enlace quedó decidido en contra');
  });
}
