/// 1.39 (fotos-inscripción, T1) — cazadores del candado de
/// red de la foto de inscripción.
///
/// Hasta la 1.38, si la op de inscripción no llegaba a
/// 'aplicada' (enviada con la confirmación perdida, en
/// 'necesita_revision' esperando decisión, en ciclo de
/// 'error'), procesarCola difería la foto +2 min PARA
/// SIEMPRE: sin quemar intentos, sin vencer y sin avisar
/// (informe 139_fotos_lentas §3-T1: 10 de 12 fotos de
/// inscripción tardaron >8 h o no completaron en 7 días).
///
/// La corrección: como el ramal gemelo del espejo sin
/// entidad, a las 24 h la espera VENCE — la fila pasa a
/// 'error' VISIBLE con su causa en ultimo_error — sin
/// subir ni completar nada (SP-01 intacto). Antes de las
/// 24 h el diferimiento de +2 min se mantiene tal cual.
///
/// Arnés: el de fase1_correcciones_fotos_test.dart (la
/// sonda _hayRed se responde con HttpOverrides locales).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos_cola.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/cola.dart' show fraseErrorFoto;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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
  HttpClient createHttpClient(SecurityContext? context) =>
      _ClienteRedOk();
}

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

/// Siembra el par de una inscripción con foto: la op padre
/// en ops_queue (en el estado dado) y la fila 'display' de
/// fotos_cola colgando de su mismo op_uuid, SIN ids (el
/// cliente aún no existe: es el candado de red).
Future<void> _sembrarInscripcionConFoto(
  Database db,
  Directory dir, {
  required String opUuid,
  required String estadoPadre,
  required Duration edad,
}) async {
  final cuando = isoHabana(ahoraHabana().subtract(edad));
  await db.insert('ops_queue', {
    'op_uuid': opUuid,
    'tipo': 'inscribir',
    'payload': jsonEncode({'nombre': 'Cliente Candado'}),
    'estado': estadoPadre,
    'creada_ts': cuando,
  });
  final archivo = File('${dir.path}/$opUuid-display.webp');
  await archivo.writeAsBytes(List.filled(2048, 7));
  await db.insert('fotos_cola', {
    'op_uuid': opUuid,
    'tipo': 'display',
    'ruta_local': archivo.path,
    'estado': 'pendiente',
    'intentos': 0,
    'creado_en': cuando,
    'actualizado_en': cuando,
  });
}

Future<Map<String, dynamic>> _fila(Database db, String opUuid) async {
  final filas = await db.query('fotos_cola',
      where: 'op_uuid = ?', whereArgs: [opUuid], limit: 1);
  return filas.first;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  setUpAll(() async {
    docs = await Directory.systemTemp.createTemp('candado_fotos_docs');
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

  test('T1 · padre en necesita_revision hace 25 h: la foto '
      'VENCE a error visible con su causa (no difiere '
      'eternamente) y nada se da por subido', () async {
    final db = await _preparar();
    await _sembrarInscripcionConFoto(db, docs,
        opUuid: 'op-insc-revision-vieja',
        estadoPadre: 'necesita_revision',
        edad: const Duration(hours: 25));
    await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    final fila = await _fila(db, 'op-insc-revision-vieja');
    expect(fila['estado'], 'error',
        reason: 'a las 24 h la espera del candado vence: '
            'en la base quedaba pendiente para siempre');
    expect('${fila['ultimo_error']}', contains('sin confirmarse'),
        reason: 'el atasco se VE con su causa, no en silencio');
    expect(fraseErrorFoto(fila['ultimo_error'] as String?),
        'La inscripción sigue sin confirmarse en el servidor');
    // SP-01: nada se subió ni se vinculó — no nació
    // ninguna op 'foto' y la fila no se completó.
    final opsFoto = await db.query('ops_queue',
        where: "tipo IN ('foto', 'foto_suplemento')");
    expect(opsFoto, isEmpty,
        reason: 'sin confirmación del servidor no hay op '
            'foto: SP-01 intacto');
    expect(fila['storage_path'], isNull);
  });

  test('T1 · padre en enviada hace 25 h: también vence '
      '(la confirmación perdida no atrapa la foto)',
      () async {
    final db = await _preparar();
    await _sembrarInscripcionConFoto(db, docs,
        opUuid: 'op-insc-enviada-vieja',
        estadoPadre: 'enviada',
        edad: const Duration(hours: 25));
    await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    final fila = await _fila(db, 'op-insc-enviada-vieja');
    expect(fila['estado'], 'error');
    expect('${fila['ultimo_error']}', contains('sin confirmarse'));
  });

  test('T1 · padre en necesita_revision hace 1 h: la '
      'foto SIGUE esperando (+2 min), sin error ni señal '
      'falsa', () async {
    final db = await _preparar();
    await _sembrarInscripcionConFoto(db, docs,
        opUuid: 'op-insc-revision-joven',
        estadoPadre: 'necesita_revision',
        edad: const Duration(hours: 1));
    await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    final fila = await _fila(db, 'op-insc-revision-joven');
    expect(fila['estado'], 'pendiente',
        reason: 'antes de las 24 h el candado difiere '
            'como siempre: la revisión puede resolverse '
            'en minutos y la foto debe poder subir sola');
    expect(fila['ultimo_error'], isNull);
    final proximo =
        DateTime.tryParse('${fila['proximo_intento_en'] ?? ''}');
    expect(proximo, isNotNull);
    final espera = proximo!.difference(ahoraHabana());
    expect(espera.inSeconds, greaterThan(0),
        reason: 'diferida al futuro, no reclamable ya');
    expect(espera.inMinutes, lessThan(10),
        reason: 'el diferimiento del candado es el de '
            'siempre (+2 min), no un castigo nuevo');
  });
}
