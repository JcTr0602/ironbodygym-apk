/// 1.39 (Yunque Y-05) — cazador: con la op padre en
/// 'error' EXENTA de la puerta de la Regla de Hierro, el
/// diferimiento del candado CRECE con la edad del padre
/// en vez de repetir +2 min hasta las 24 h.
///
/// En la base, ese caso estrecho dejaba el teléfono
/// despertando cada ~2 min durante un día entero
/// (~700 despertares con su push completo): la puerta
/// no corta el ciclo (la op está exenta) y la rama del
/// candado volvía a diferir lo mismo, reprogramando el
/// despertador T3 para ese vencimiento.
///
/// La garantía no se toca: la foto sigue 'pendiente',
/// el despertador apunta a su vencimiento y el
/// vencimiento T1 de las 24 h sigue mandando. Y con el
/// padre recién caído en 'error' el +2 min de siempre
/// se mantiene (un error fresco puede resolverse en
/// minutos).
///
/// Arnés: el de fotos_inscripcion_candado_test.dart +
/// el gancho del despertador de
/// fotos_inscripcion_despertador_test.dart.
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

/// Siembra una inscripción con foto cuyo padre está en
/// 'error' EXENTO de la puerta (dormido en su backoff:
/// proximo_reintento en el futuro), con la edad dada.
Future<void> _sembrarPadreEnErrorExento(
  Database db,
  Directory dir, {
  required String opUuid,
  required Duration edad,
}) async {
  final cuando = isoHabana(ahoraHabana().subtract(edad));
  await db.insert('ops_queue', {
    'op_uuid': opUuid,
    'tipo': 'inscribir',
    'payload': jsonEncode({'nombre': 'Cliente Candado'}),
    'estado': 'error',
    'intentos': 3,
    'creada_ts': cuando,
    'proximo_reintento':
        ahoraUtcReal().add(const Duration(hours: 2)).toIso8601String(),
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

Duration _esperaDe(Map<String, dynamic> fila) {
  final proximo =
      DateTime.tryParse('${fila['proximo_intento_en'] ?? ''}');
  expect(proximo, isNotNull,
      reason: 'la fila quedó diferida con su vencimiento');
  return proximo!.difference(ahoraHabana());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  final esperas = <Duration>[];

  setUpAll(() async {
    docs = await Directory.systemTemp.createTemp('y05_docs');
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

  test('Y-05 · padre en error exento hace 3 h: el '
      'diferimiento ya NO es +2 min — crece a la banda '
      'de 30 min y el despertador apunta a ella', () async {
    final db = await _preparar();
    await _sembrarPadreEnErrorExento(db, docs,
        opUuid: 'op-error-viejo', edad: const Duration(hours: 3));
    await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    final fila = await _fila(db, 'op-error-viejo');
    expect(fila['estado'], 'pendiente',
        reason: 'la foto sigue esperando al padre: ni '
            'error falso ni subida sin confirmación');
    final espera = _esperaDe(fila);
    expect(espera.inMinutes, greaterThanOrEqualTo(20),
        reason: 'en la base difería +2 min y el teléfono '
            'despertaba ~700 veces en 24 h');
    expect(espera.inMinutes, lessThanOrEqualTo(40),
        reason: 'la banda de las 2–8 h es 30 min: la foto '
            'no queda castigada más allá de su escalera');
    expect(esperas, hasLength(1),
        reason: 'el despertador T3 se programó para el '
            'vencimiento diferido');
    expect(esperas.single.inMinutes, greaterThanOrEqualTo(20),
        reason: 'el despertador hereda la banda crecida, '
            'no el +2 min');
    expect(esperas.single.inMinutes, lessThanOrEqualTo(40));
  });

  test('Y-05 · padre en error exento hace 5 min: el '
      '+2 min de siempre se mantiene (un error fresco '
      'puede resolverse en minutos)', () async {
    final db = await _preparar();
    await _sembrarPadreEnErrorExento(db, docs,
        opUuid: 'op-error-fresco', edad: const Duration(minutes: 5));
    await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    final fila = await _fila(db, 'op-error-fresco');
    expect(fila['estado'], 'pendiente');
    final espera = _esperaDe(fila);
    expect(espera.inSeconds, greaterThan(0),
        reason: 'diferida al futuro, no reclamable ya');
    expect(espera.inMinutes, lessThanOrEqualTo(5),
        reason: 'recién caído el padre, la foto conserva '
            'su reintento rápido de siempre');
  });
}
