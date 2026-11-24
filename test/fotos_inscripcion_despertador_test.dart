/// 1.39 (fotos-inscripción, T3) — cazadores del
/// despertador propio de las fotos diferidas.
///
/// Hasta la 1.38, una fila diferida (candado +2 min,
/// backoff de red, gracia de huérfana +2 h) solo volvía
/// a intentarse si OTRO ciclo corría tras su
/// vencimiento: el Foreground Service se detiene en
/// cuanto nada es «reclamable» (una fila en backoff no
/// lo es) y nadie lo despertaba al vencer — el drenaje
/// llegaba en ráfagas de madrugada con esperas de
/// 8-55 h (informe 139_fotos_lentas §3-T3).
///
/// La corrección: al cerrar cada ciclo, procesarCola
/// registra un one-off de WorkManager para el
/// vencimiento más temprano entre las diferidas. Aquí
/// el registro se observa con el gancho
/// [FotosColaService.despertadorParaTest], sin canal de
/// plataforma.
///
/// Arnés: el de fase1_correcciones_fotos_test.dart.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos_cola.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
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

Future<void> _sembrarDiferida(
  Database db,
  Directory dir, {
  required String opUuid,
  required Duration dentroDe,
  int intentos = 1,
}) async {
  final archivo = File('${dir.path}/$opUuid-display.webp');
  await archivo.writeAsBytes(List.filled(2048, 7));
  final ahora = isoHabana(ahoraHabana());
  await db.insert('fotos_cola', {
    'op_uuid': opUuid,
    'tipo': 'display',
    'cliente_id': 777,
    'ruta_local': archivo.path,
    'estado': 'pendiente',
    'intentos': intentos,
    'proximo_intento_en':
        isoHabana(ahoraHabana().add(dentroDe)),
    'creado_en': ahora,
    'actualizado_en': ahora,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  final esperas = <Duration>[];

  setUpAll(() async {
    docs = await Directory.systemTemp.createTemp('despertador_fotos_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    HttpOverrides.global = _OverridesRedOk();
  });

  tearDownAll(() async {
    HttpOverrides.global = null;
    FotosColaService.despertadorParaTest = null;
    try {
      await docs.delete(recursive: true);
    } catch (_) {}
  });

  setUp(() {
    esperas.clear();
    FotosColaService.despertadorParaTest = (espera) async {
      esperas.add(espera);
    };
  });

  test('T3 · fila en backoff (+30 min): el ciclo deja '
      'puesto su despertador para el vencimiento y no '
      'la reclama antes de tiempo', () async {
    final db = await _preparar();
    await _sembrarDiferida(db, docs,
        opUuid: 'op-backoff-30', dentroDe: const Duration(minutes: 30));
    await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    expect(esperas, hasLength(1),
        reason: 'en la base nadie programaba nada al '
            'diferir: la fila esperaba al próximo ciclo '
            'ajeno que corriera tras su vencimiento');
    expect(esperas.single.inMinutes, greaterThan(20),
        reason: 'el despertador apunta al vencimiento '
            'del backoff, no a «ya» ni a la hora del '
            'timer periódico');
    expect(esperas.single.inMinutes, lessThanOrEqualTo(30));
    final filas = await db.query('fotos_cola',
        where: 'op_uuid = ?', whereArgs: ['op-backoff-30']);
    expect(filas.single['estado'], 'pendiente');
    expect(filas.single['worker_id'], isNull,
        reason: 'diferida sin reclamar: el despertador '
            'no adelanta el intento, lo garantiza');
  });

  test('T3 · sin filas diferidas no se programa ningún '
      'despertador', () async {
    final db = await _preparar();
    await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    expect(esperas, isEmpty,
        reason: 'cola sin diferimientos = sin one-off: '
            'no se despierta al sistema por nada');
  });

  test('T3 · una fila muerta (intentos agotados) no '
      'gana despertador: su salida es el reintento '
      'manual, como hasta ahora', () async {
    final db = await _preparar();
    await _sembrarDiferida(db, docs,
        opUuid: 'op-muerta',
        dentroDe: const Duration(minutes: 30),
        intentos: 5);
    await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    expect(esperas, isEmpty,
        reason: 'la selección del despachador exige '
            'intentos < 5: una fila agotada no es '
            'reclamable ni con despertador');
  });

  test('T3 · con varias diferidas manda el vencimiento '
      'MÁS TEMPRANO', () async {
    final db = await _preparar();
    await _sembrarDiferida(db, docs,
        opUuid: 'op-difiere-2h', dentroDe: const Duration(hours: 2));
    await _sembrarDiferida(db, docs,
        opUuid: 'op-difiere-10m',
        dentroDe: const Duration(minutes: 10));
    await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    expect(esperas, hasLength(1));
    expect(esperas.single.inMinutes, lessThanOrEqualTo(10),
        reason: 'el despertador es para la primera que '
            'vence; al correr ese ciclo, el siguiente '
            'vencimiento se reprograma solo');
    expect(esperas.single.inMinutes, greaterThan(3));
  });
}
