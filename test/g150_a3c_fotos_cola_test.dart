/// 1.50 · Oleada 2C — piezas de fotos_cola:
/// - A3c-19: contarPendientesReclamables alineado con el
///   despachador (escape por antigüedad y File.length()
///   solo cuando tamano_bytes IS NULL).
/// - A3c-24: los cortes de antigüedad de
///   _descartarHuerfanasViejas y limpiarHuerfanos comparan
///   por epoch (SA-04), no como texto ISO.
/// Arnés: el de fase1_correcciones_fotos_test.dart.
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

Future<void> _sembrarOriginal(
  Database db,
  Directory dir, {
  required String opUuid,
  required int bytes,
  int? tamanoBytes,
  bool conTamano = true,
  Duration antiguedad = Duration.zero,
}) async {
  final archivo = File('${dir.path}/$opUuid-original.jpg');
  await archivo.writeAsBytes(List.filled(bytes, 7));
  final creado = ahoraHabana().subtract(antiguedad);
  await db.insert('fotos_cola', {
    'op_uuid': opUuid,
    'tipo': 'original',
    'cliente_id': 920,
    'ruta_local': archivo.path,
    'estado': 'pendiente',
    'intentos': 0,
    'creado_en': isoHabana(creado),
    'actualizado_en': isoHabana(creado),
    if (conTamano) 'tamano_bytes': tamanoBytes ?? bytes,
  });
}

Future<void> _sembrarCobro(Database db) async {
  await db.insert('ops_queue', {
    'op_uuid': 'op-cobro-a3c19',
    'tipo': 'pago_mensual',
    'payload': jsonEncode({'cliente_id': 920}),
    'estado': 'pendiente',
    'creada_ts': isoHabana(ahoraHabana()),
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  setUpAll(() async {
    docs = await Directory.systemTemp.createTemp('g150_a3c_docs');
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

  group('A3c-19 · conteo alineado con procesarCola', () {
    test('la original GRANDE con más de 7 días cuenta aunque '
        'haya un cobro en cola (escape por antigüedad)', () async {
      final db = await _preparar();
      await _sembrarOriginal(db, docs,
          opUuid: 'op-vieja-grande',
          bytes: 2 * 1024 * 1024,
          antiguedad: const Duration(days: 8));
      await _sembrarCobro(db);
      expect(
          await FotosColaService.instance
              .contarPendientesReclamables(),
          1,
          reason: 'procesarCola la reclamaría por el escape '
              'F1E-20 (el escape no exige ops vacía): el conteo '
              'que gobierna el FGS debe verla');
    });

    test('la original grande RECIENTE con cobro en cola no '
        'cuenta (sin escape no hay vía)', () async {
      final db = await _preparar();
      await _sembrarOriginal(db, docs,
          opUuid: 'op-nueva-grande', bytes: 2 * 1024 * 1024);
      await _sembrarCobro(db);
      expect(
          await FotosColaService.instance
              .contarPendientesReclamables(),
          0);
    });

    test('tamano_bytes NULO: el conteo mide el archivo — '
        'pequeño sin ops cuenta, grande sin ops no', () async {
      final db = await _preparar();
      await _sembrarOriginal(db, docs,
          opUuid: 'op-nula-peq',
          bytes: 100 * 1024,
          conTamano: false);
      expect(
          await FotosColaService.instance
              .contarPendientesReclamables(),
          1,
          reason: 'sin columna, File.length() da 100 KB: la '
              'vía inmediata del despachador aplica');
      await _sembrarOriginal(db, docs,
          opUuid: 'op-nula-grande',
          bytes: 2 * 1024 * 1024,
          conTamano: false);
      expect(
          await FotosColaService.instance
              .contarPendientesReclamables(),
          1,
          reason: 'la grande sin columna mide 2 MB por '
              'File.length(): no entra en la vía inmediata y '
              'el total no se mueve');
    });

    test('con columna, la columna manda y el archivo no se '
        'mide: columna pequeña con archivo grande cuenta',
        () async {
      final db = await _preparar();
      await _sembrarOriginal(db, docs,
          opUuid: 'op-columna-manda-conteo',
          bytes: 2 * 1024 * 1024,
          tamanoBytes: 100 * 1024);
      expect(
          await FotosColaService.instance
              .contarPendientesReclamables(),
          1,
          reason: 'tamano_bytes=100 KB manda (B-3a): si el '
              'conteo midiera el archivo (2 MB) daría 0');
    });
  });

  group('A3c-24 · cortes por epoch (SA-04)', () {
    Future<void> sembrarError(Database db, String opUuid,
        {required Duration antiguedad}) async {
      final t = ahoraHabana().subtract(antiguedad);
      await db.insert('fotos_cola', {
        'op_uuid': opUuid,
        'tipo': 'display',
        'cliente_id': 920,
        'ruta_local': '${docs.path}/$opUuid.jpg',
        'estado': 'error',
        'intentos': 5,
        'ultimo_error': 'op padre rechazada por el servidor',
        'creado_en': isoHabana(t),
        'actualizado_en': isoHabana(t),
      });
    }

    test('_descartarHuerfanasViejas borra la de >24 h y '
        'conserva la reciente (vía procesarCola)', () async {
      final db = await _preparar();
      await sembrarError(db, 'op-huerfana-vieja',
          antiguedad: const Duration(hours: 25));
      await sembrarError(db, 'op-huerfana-nueva',
          antiguedad: const Duration(hours: 1));
      await FotosColaService.instance
          .procesarCola()
          .timeout(const Duration(seconds: 60));
      final quedan = await db.query('fotos_cola',
          columns: ['op_uuid']);
      expect([for (final f in quedan) f['op_uuid']],
          ['op-huerfana-nueva'],
          reason: 'el corte de 24 h por epoch descarta solo '
              'la vieja; la reciente puede ser una poda en curso');
    });

    test('limpiarHuerfanos purga la completada de >7 días y '
        'conserva la reciente', () async {
      final db = await _preparar();
      final dirFotos = Directory('${docs.path}/fotos');
      await dirFotos.create(recursive: true);
      Future<void> sembrarCompletada(String opUuid,
          {required Duration antiguedad}) async {
        final archivo = File('${dirFotos.path}/$opUuid.jpg');
        await archivo.writeAsBytes(List.filled(64, 3));
        final t = ahoraHabana().subtract(antiguedad);
        await db.insert('fotos_cola', {
          'op_uuid': opUuid,
          'tipo': 'display',
          'ruta_local': archivo.path,
          'estado': 'completada',
          'intentos': 1,
          'creado_en': isoHabana(t),
          'actualizado_en': isoHabana(t),
        });
      }

      await sembrarCompletada('op-completada-vieja',
          antiguedad: const Duration(days: 8));
      await sembrarCompletada('op-completada-nueva',
          antiguedad: const Duration(days: 1));
      await FotosColaService.instance.limpiarHuerfanos();
      final quedan = await db.query('fotos_cola',
          columns: ['op_uuid']);
      expect([for (final f in quedan) f['op_uuid']],
          ['op-completada-nueva'],
          reason: 'el corte de 7 días por epoch purga solo '
              'la vieja');
    });

    test('contrato de fuente: ningún corte de estos dos '
        'barridos compara actualizado_en como texto', () {
      final src = File('lib/fotos_cola.dart').readAsStringSync();
      expect(src.contains('actualizado_en < ?'), isFalse);
      expect(
          "strftime('%s', actualizado_en)".allMatches(src).length,
          greaterThanOrEqualTo(2),
          reason: 'ambos barridos comparan por epoch');
    });
  });
}
