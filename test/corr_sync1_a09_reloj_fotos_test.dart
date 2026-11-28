/// SYNC-1 A-09 (auditoría Neon 4, CONFIRMADA condicionada a
/// la zona del teléfono): cuatro ventanas de 24 h de
/// fotos_cola restaban ahoraHabana().difference(parseado).
/// ahoraHabana() es un DateTime NAIVE con los campos de
/// pared de La Habana: su instante solo coincide con el
/// real si el teléfono está en la zona de La Habana. Los
/// valores parseados (isoHabana con offset) sí son instantes
/// exactos, así que fuera de esa zona cada ventana se movía
/// con la diferencia de zona (un teléfono en UTC vencía los
/// candados 5 h tarde; uno al este, antes de tiempo).
/// El arreglo resta ahoraUtcReal().difference(...) — el
/// precedente ya existía en el mismo archivo (edad del
/// padre en el descarte de huérfanas).
///
/// ⚠️ ESTE ARCHIVO SE CORRE CON TZ DISTINTO DE
/// America/Havana (TZ=UTC): con la zona local en La Habana
/// el código viejo y el nuevo coinciden — esa es justo la
/// naturaleza condicional del defecto. Bajo UTC, el reloj
/// viejo mide 21 h donde han pasado 26 h.
///
/// Conductual (BD pura, vía procesarCola → el barrido
/// _vencerCandadosInscripcion corre al inicio, antes de la
/// red): foto pendiente sin vincular cuya op de inscripción
/// lleva 26 h sin confirmarse ⇒ vence a 'error' visible.
/// Control con 20 h: el candado NO vence.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos_cola.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// --- Red falsa para _hayRed (solo se usa statusCode) ---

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

// --- Arnés (el de fase135_sp01 / corr A-03) ---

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

/// ISO con offset de La Habana del instante real de hace
/// [horas] horas — el formato exacto que la app guarda en
/// creada_ts/creado_en.
String _isoDeHace(double horas) {
  final instante = DateTime.now()
      .subtract(Duration(minutes: (horas * 60).round()));
  return isoHabana(aHabana(instante));
}

Future<void> _sembrarCandado(
  Database db,
  Directory dir, {
  required String opUuid,
  required double horas,
}) async {
  final s = _isoDeHace(horas);
  final archivo = File('${dir.path}/$opUuid-display.webp');
  await archivo.writeAsBytes(List.filled(1024, 7));
  await db.insert('ops_queue', {
    'op_uuid': opUuid,
    'tipo': 'inscribir_cliente',
    'payload': '{}',
    'estado': 'pendiente',
    'creada_ts': s,
  });
  await db.insert('fotos_cola', {
    'op_uuid': opUuid,
    'tipo': 'display',
    'ruta_local': archivo.path,
    'estado': 'pendiente',
    'intentos': 0,
    'creado_en': s,
    'actualizado_en': s,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('A-09 · conductual (BD pura, zona local != Habana)', () {
    late Directory dir;

    setUpAll(() async {
      HttpOverrides.global = _OverridesRedOk();
      dir = await Directory.systemTemp.createTemp('a09_fotos');
    });

    tearDownAll(() async {
      HttpOverrides.global = null;
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    test('op de inscripción de 26 h: el candado vence a '
        'error visible', () async {
      final db = await _preparar();
      await _sembrarCandado(db, dir,
          opUuid: 'a09-op-vieja', horas: 26);

      await FotosColaService.instance.procesarCola();

      final filas = await db.query('fotos_cola',
          columns: ['estado', 'ultimo_error'],
          where: 'op_uuid = ?',
          whereArgs: ['a09-op-vieja']);
      expect(filas, hasLength(1));
      expect(filas.first['estado'], 'error',
          reason: 'han pasado 26 h reales: el candado debió '
              'vencer; con el reloj naive la resta medía '
              '~21 h bajo UTC y la foto esperaba para siempre');
      expect('${filas.first['ultimo_error']}',
          contains('La inscripción sigue sin confirmarse'));
    });

    test('op de inscripción de 20 h: el candado NO vence',
        () async {
      final db = await _preparar();
      await _sembrarCandado(db, dir,
          opUuid: 'a09-op-joven', horas: 20);

      await FotosColaService.instance.procesarCola();

      final filas = await db.query('fotos_cola',
          columns: ['estado', 'ultimo_error'],
          where: 'op_uuid = ?',
          whereArgs: ['a09-op-joven']);
      expect(filas, hasLength(1));
      expect('${filas.first['ultimo_error']}',
          isNot(contains('La inscripción sigue sin confirmarse')),
          reason: 'con 20 h (< 24 h) el candado sigue vivo: '
              'la ventana no se acortó de más');
    });
  });

  group('A-09 · contrato de fuente', () {
    test('fotos_cola ya no resta con el reloj naive en '
        'ninguna ventana', () {
      final f = File('lib/fotos_cola.dart').readAsStringSync();
      expect(f, isNot(contains('ahoraHabana().difference(')),
          reason: 'queda una ventana restando el reloj naive '
              'de pared contra instantes parseados');
      final restasUtc =
          'ahoraUtcReal().difference('.allMatches(f).length;
      expect(restasUtc, greaterThanOrEqualTo(5),
          reason: 'las 4 ventanas corregidas + el precedente '
              'del descarte de huérfanas deben restar en UTC '
              'real (hay $restasUtc)');
    });
  });
}
