/// Reconciliación 1.36 · salud del índice FTS de clientes
/// (136-13 y 136-14): la sonda de arranque y la reconstrucción
/// comparten el barrido del padrón; dos agujeros dejaban el
/// índice enfermo para siempre o validaban un duplicado:
///
/// - 136-13: una fila de `clientes` cuyo JSON decodifica pero
///   NO es un mapa entraba en los ids esperados sin poder
///   entrar nunca en el índice (la reconstrucción repuebla
///   desde los mapas): la sonda declaraba el índice enfermo
///   en cada arranque y la reconstrucción se descartaba.
/// - 136-14: la comparación por conjunto de ids no veía un
///   duplicado exacto (mismo id y misma firma dos veces).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return await LocalDb.instance.db;
}

/// Cierra y reabre la MISMA base (sin borrar el archivo):
/// la reparación FTS de arranque vuelve a correr.
Future<Database> _reabrirMisma() async {
  await LocalDb.resetParaTest(borrarArchivo: false);
  return await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('136-13 · una fila JSON-válido-no-mapa no condena el '
      'índice: la reconstrucción converge y la búsqueda vive',
      () async {
    var db = await _abrirDbVacia();
    await db.insert('clientes', {
      'id': 1,
      'data': jsonEncode(
          {'id': 1, 'nombre': 'Cliente Mapa', 'telefono': '58191111'}),
      'sync_seq': 1,
    });
    await db.insert('clientes', {
      'id': 2,
      // JSON válido que NO es un mapa: no indexable.
      'data': '[1,2,3]',
      'sync_seq': 2,
    });

    db = await _reabrirMisma();

    // El índice existe y contiene exactamente al cliente-mapa:
    // con el agujero, la verificación de la reconstrucción
    // fallaba siempre y la tabla se descartaba entera.
    final filas = await db.rawQuery('SELECT id FROM clientes_fts');
    expect(filas.map((r) => r['id']), [1],
        reason: 'la fila no-mapa condenó el índice FTS (136-13)');
    expect(await LocalDb.instance.buscarClientesFtsIds('mapa'), [1]);
  });

  test('136-14 · un duplicado exacto en el índice se detecta '
      'y la reconstrucción lo limpia', () async {
    var db = await _abrirDbVacia();
    await db.insert('clientes', {
      'id': 1,
      'data': jsonEncode(
          {'id': 1, 'nombre': 'Cliente Mapa', 'telefono': '58191111'}),
      'sync_seq': 1,
    });
    db = await _reabrirMisma();
    var filas = await db.rawQuery('SELECT id FROM clientes_fts');
    expect(filas, hasLength(1));

    // Duplicado exacto plantado a mano (mismo id y firma).
    final f = (await db.rawQuery(
            'SELECT nombre_norm, telefonos, id FROM clientes_fts'))
        .single;
    await db.insert('clientes_fts', {
      'nombre_norm': f['nombre_norm'],
      'telefonos': f['telefonos'],
      'id': f['id'],
    });
    filas = await db.rawQuery('SELECT id FROM clientes_fts');
    expect(filas, hasLength(2));

    db = await _reabrirMisma();

    // La sonda lo declara enfermo (conteo crudo) y la
    // reconstrucción deja una sola fila: con la comparación
    // por conjunto, el duplicado pasaba por sano.
    filas = await db.rawQuery('SELECT id FROM clientes_fts');
    expect(filas, hasLength(1),
        reason: 'el duplicado exacto sobrevivió a la sonda (136-14)');
    expect(await LocalDb.instance.buscarClientesFtsIds('mapa'), [1]);
  });
}
