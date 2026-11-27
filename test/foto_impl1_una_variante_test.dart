/// FOTO-IMPL-1 (adjudicación del frente Fotos, §1(a) y §1(e)):
/// encolar la foto de un cliente y la de un suplemento genera
/// EXACTAMENTE una fila 'display' por foto — ninguna 'thumb',
/// ninguna 'original'. Es el mismo pipeline para ambas entidades.
///
/// El canal nativo de compresión se simula como en
/// fase134_fotos_variantes_test.dart (escribe el destino tal cual).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_image_compress_common/flutter_image_compress_common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos_cola.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  setUpAll(() async {
    docs = await Directory.systemTemp.createTemp('foto_impl1_docs');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => docs.path);
    FlutterImageCompressPlatform.instance = FlutterImageCompressCommon();
    FlutterImageCompress.validator.ignoreCheckSupportPlatform = true;
    messenger.setMockMethodCallHandler(
        const MethodChannel('flutter_image_compress'), (call) async {
      if (call.method != 'compressWithFileAndGetFile') return null;
      final args = call.arguments as List;
      final fuente = args[0] as String;
      final destino = args[4] as String;
      final f = File(destino);
      await f.parent.create(recursive: true);
      await f.writeAsBytes(await File(fuente).readAsBytes());
      return destino;
    });
  });

  Future<File> fotoOrigen(String nombre) async {
    final origen = File('${docs.path}/$nombre');
    await origen.writeAsBytes(List.generate(64, (i) => i % 251));
    return origen;
  }

  test('cliente: exactamente 1 fila display, ninguna thumb/original',
      () async {
    final db = await _preparar();
    await db.insert('clientes', {
      'id': 7,
      'data': jsonEncode({'nombre': 'Siete'}),
      'sync_seq': 1,
    });
    final origen = await fotoOrigen('origen_cli.jpg');
    final n = await FotosColaService.instance.encolarFoto(
        opUuid: 'op-impl1-cli', clienteId: 7,
        rutaOriginal: origen.path);
    expect(n, 1);
    final filas = await db.query('fotos_cola',
        where: 'op_uuid = ?', whereArgs: ['op-impl1-cli']);
    expect(filas, hasLength(1));
    expect(filas.single['tipo'], 'display');
    expect(
        filas.where((f) => f['tipo'] == 'thumb' || f['tipo'] == 'original'),
        isEmpty);
  });

  test('suplemento: exactamente 1 fila display, ninguna '
      'thumb/original', () async {
    final db = await _preparar();
    await db.insert('suplementos', {
      'id': 3,
      'data': jsonEncode({'nombre': 'Proteína'}),
      'sync_seq': 1,
      'moneda': 'CUP',
    });
    final origen = await fotoOrigen('origen_sup.jpg');
    final n = await FotosColaService.instance.encolarFoto(
        opUuid: 'op-impl1-sup', suplementoId: 3,
        rutaOriginal: origen.path);
    expect(n, 1);
    final filas = await db.query('fotos_cola',
        where: 'op_uuid = ?', whereArgs: ['op-impl1-sup']);
    expect(filas, hasLength(1));
    expect(filas.single['tipo'], 'display');
    expect(filas.single['suplemento_id'], 3);
    expect(
        filas.where((f) => f['tipo'] == 'thumb' || f['tipo'] == 'original'),
        isEmpty);
    // El espejo del suplemento queda vinculado a la display.
    final filasSup = await db.query('suplementos',
        columns: ['data'], where: 'id = ?', whereArgs: [3]);
    final data = jsonDecode(filasSup.first['data'] as String)
        as Map<String, dynamic>;
    expect(data['foto_local'], endsWith('-display.webp'));
  });
}
