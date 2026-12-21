// ============================================================
// ACT-153 R-01 — lecturas selectivas del espejo de clientes
// en Actividad:
//
// (a) clientesConMarcaProtegido: el precorte SQL por
//     json_extract devuelve un SUPERCONJUNTO de los
//     protegidos y, compuesto con el predicado exacto
//     clienteEstaProtegido, el MISMO conjunto que el
//     barrido allMirror de siempre.
// (b) los candidatos de _clienteUnicoPorNombre salen del
//     índice FTS de nombres: buscarClientesFtsIds
//     encuentra al cliente por su nombre normalizado.
// ============================================================
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/cliente_protegido.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  test(
      'R-01a · el precorte + el predicado exacto = el '
      'conjunto protegido de siempre', () async {
    await _abrirDbVacia();
    final db = LocalDb.instance;
    await db.upsertMirror('clientes', 1,
        {'nombre': 'Uno', 'protegido': 1}, 101);
    await db.upsertMirror('clientes', 2,
        {'nombre': 'Dos', 'protegido': 0}, 102);
    await db.upsertMirror('clientes', 3,
        {'nombre': 'Tres', 'protegido': 'false'}, 103);
    await db.upsertMirror(
        'clientes', 4, {'nombre': 'Cuatro'}, 104);
    await db.upsertMirror('clientes', 5,
        {'nombre': 'Cinco', 'protegido': true}, 105);
    await db.upsertMirror('clientes', 6,
        {'nombre': 'Seis', 'protegido': 'si'}, 106);
    await db.upsertMirror('clientes', 7,
        {'nombre': 'Siete', 'protegido': 'FALSE'}, 107);
    await db.upsertMirror('clientes', 8,
        {'nombre': 'Ocho', 'protegido': '0'}, 108);

    final precorte = await db.clientesConMarcaProtegido();
    final idsPrecorte =
        precorte.map((c) => c['id'] as int).toSet();
    // Superconjunto: dentro los protegidos y los valores
    // presentes no-«no»; fuera el 0, el 'false', el '0' y
    // el ausente. 'FALSE' entra como CANDIDATO (SQL no
    // pliega mayúsculas) y el predicado lo descarta.
    expect(idsPrecorte, {1, 5, 6, 7});

    final viaPrecorte = precorte
        .where(clienteEstaProtegido)
        .map((c) => c['id'] as int)
        .toSet();
    final viaBarrido = (await db.allMirror('clientes'))
        .where(clienteEstaProtegido)
        .map((c) => c['id'] as int)
        .toSet();
    expect(viaPrecorte, viaBarrido);
    expect(viaBarrido, {1, 5, 6});
  });

  test(
      'R-01b · el índice FTS encuentra al cliente por '
      'nombre (la vía de candidatos del detalle)', () async {
    await _abrirDbVacia();
    final db = LocalDb.instance;
    await db.upsertMirror(
        'clientes', 11, {'nombre': 'María Rodríguez'}, 111);
    await db.upsertMirror(
        'clientes', 12, {'nombre': 'Pedro Pérez'}, 112);
    await db.upsertMirror(
        'clientes', 13, {'nombre': 'María Fernanda'}, 113);
    final ids = await db.buscarClientesFtsIds('María Rodríguez');
    expect(ids, contains(11));
    expect(ids, isNot(contains(12)));
    final filas = await db.mirrorPorIds('clientes', ids);
    expect(
        filas.any((c) =>
            c['id'] == 11 && '${c['nombre']}' == 'María Rodríguez'),
        isTrue);
  });
}
