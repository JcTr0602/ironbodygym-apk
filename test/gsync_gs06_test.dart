/// Tests 1.39 (Argón GSYNC-TOTAL GS-06, sub-pieza ii) — el
/// drenado de fotos y la tanda de comprobantes honran el
/// presupuesto de la corrida.
///
/// Hasta aquí, procesarCola() y ComprobantesService.procesar()
/// se invocaban dentro del ciclo solo con el punto de
/// control del lock: contra una red en negro, el drenado
/// sostenía el ciclo más allá del corte de push/pull. Con
/// el corte compartido, un presupuesto ya agotado detiene
/// ambos drenados SIN tocar ni una fila (las fotos y los
/// comprobantes esperan al próximo ciclo con sus intentos
/// intactos).
///
/// Las sub-piezas (i), (iii) y (iv) son de cableado interno
/// (el push de arranque recibe el corte compartido; el PUT
/// simple baja a 45 s × 2; _uploadUnaPorUna usa
/// _timeoutPara): sin superficie observable sin relojes de
/// minutos, quedan cubiertas por construcción y analyze.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/comprobantes.dart';
import 'package:ironbody_gym/fotos_cola.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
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

/// Un corte nacido agotado: presupuesto cero.
CorteManifiesto _corteAgotado() =>
    CorteManifiesto(presupuesto: Duration.zero, maxFallosTransporte: 3);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  setUpAll(() async {
    docs = await Directory.systemTemp.createTemp('gs06_docs');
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

  test('GS-06 ii: procesarCola con el presupuesto agotado '
      'no toca ni una foto', () async {
    final db = await _preparar();
    final ahora = isoHabana(ahoraHabana());
    final archivo = File('${docs.path}/op-gs06-display.webp');
    await archivo.writeAsBytes(List.filled(2048, 7));
    await db.insert('fotos_cola', {
      'op_uuid': 'op-gs06',
      'tipo': 'display',
      'cliente_id': 401,
      'ruta_local': archivo.path,
      'estado': 'pendiente',
      'intentos': 0,
      'creado_en': ahora,
      'actualizado_en': ahora,
    });

    final subidas = await FotosColaService.instance
        .procesarCola(corte: _corteAgotado())
        .timeout(const Duration(seconds: 60));
    expect(subidas, 0);

    final filas = await db.query('fotos_cola',
        columns: ['estado', 'intentos'],
        where: 'op_uuid = ?',
        whereArgs: ['op-gs06']);
    expect(filas.single['estado'], 'pendiente',
        reason: 'el drenado se detiene en la puerta del '
            'presupuesto: la fila ni se reclama');
    expect(filas.single['intentos'], 0);
  });

  test('GS-06 ii: la tanda de comprobantes con el '
      'presupuesto agotado no toca ni una fila', () async {
    final db = await _preparar();
    final archivo = File('${docs.path}/comp-gs06.jpg');
    await archivo.writeAsBytes(List.filled(1024, 3));
    await db.insert('comprobantes_pago', {
      'comprobante_uuid': 'comp-gs06',
      'ruta_local': archivo.path,
      'storage_path': 'comprobantes/comp-gs06.jpg',
      'estado': 'pendiente',
      'creado_en': isoHabana(ahoraHabana()),
      'intentos': 0,
      'proximo_intento_en': 0,
      'generacion': 0,
    });

    final subidos = await ComprobantesService.instance
        .procesar(corte: _corteAgotado())
        .timeout(const Duration(seconds: 60));
    expect(subidos, 0);

    final filas = await db.query('comprobantes_pago',
        columns: ['estado', 'intentos'],
        where: 'comprobante_uuid = ?',
        whereArgs: ['comp-gs06']);
    expect(filas.single['estado'], 'pendiente',
        reason: 'la tanda se detiene en la primera fila '
            'con el presupuesto agotado');
    expect(filas.single['intentos'], 0);
  });
}
