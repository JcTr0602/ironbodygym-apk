/// 1.49 (A6a-01/A6c-05/A6c-07): paridad de los precortes en
/// SQL de LocalDb contra el patrón anterior (allMirror entero
/// + filtro exacto en Dart). El precorte es un superconjunto:
/// tras aplicar el predicado del llamador, el conjunto debe
/// ser idéntico; y mirrorPorIdsCompleto debe dar la misma
/// forma de mapa que allMirror (id desde columna + moneda de
/// columna cuando el JSON no la trae).
library;

@Timeout(Duration(minutes: 5))
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart' show esFiadoPendienteVenta;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _venta(int id, Map<String, dynamic> data) =>
    LocalDb.instance.upsertMirror('ventas_suplementos', id, data, 1);

/// Venta insertada en crudo (sin columnas dedicadas): simula
/// una fila vieja sin backfill v61 (cliente_id en NULL).
Future<void> _ventaSinColumnas(int id, Map<String, dynamic> data) async {
  final d = await LocalDb.instance.db;
  await d.insert('ventas_suplementos', {
    'id': id,
    'data': jsonEncode(data),
    'sync_seq': 1,
  });
}

Set<int> _ids(List<Map<String, dynamic>> filas) =>
    filas.map((f) => (f['id'] as num).toInt()).toSet();

Future<void> _cargarDatos() async {
  // Ventas de suplementos.
  await _venta(1, {'id': 1, 'cliente_id': 5, 'total': 100, 'fecha': '2026-10-01'});
  await _venta(2, {'id': 2, 'cliente_id': 7, 'total': 200, 'fecha': '2026-10-02'});
  // Fiada a 5 con cliente_id de otro (el predicado es OR).
  await _venta(3, {
    'id': 3,
    'cliente_id': 7,
    'fiado_cliente_id': 5,
    'es_fiado': 1,
    'total': 300,
    'fecha': '2026-10-03',
  });
  // Fiada a 5 sin cliente_id, flag como texto.
  await _venta(4, {
    'id': 4,
    'fiado_cliente_id': 5,
    'es_fiado': 'true',
    'total': 400,
    'fecha': '2026-10-04',
  });
  // Fiada ya saldada de 7.
  await _venta(5, {
    'id': 5,
    'cliente_id': 7,
    'es_fiado': true,
    'fiado_saldado': 1,
    'total': 500,
    'fecha': '2026-10-05',
  });
  // Sin columnas dedicadas (fila vieja): fiada a 5.
  await _ventaSinColumnas(6, {
    'id': 6,
    'fiado_cliente_id': 5,
    'es_fiado': 1,
    'total': 600,
    'fecha': '2026-10-06',
  });
  // Reservas.
  await LocalDb.instance.upsertMirror('reservas', 11,
      {'id': 11, 'cliente_id': 5, 'suplemento_id': 21, 'estado': 'reservada'}, 1);
  await LocalDb.instance.upsertMirror('reservas', 12,
      {'id': 12, 'cliente_id': 7, 'suplemento_id': 22, 'estado': 'reservada'}, 1);
  await LocalDb.instance.upsertMirror('reservas', 13,
      {'id': 13, 'cliente_id': '5', 'suplemento_id': 21, 'estado': 'solicitada'}, 1);
  // Suplementos (el 21 sin moneda en el JSON: la columna la trae).
  await LocalDb.instance.upsertMirror('suplementos', 21,
      {'id': 21, 'nombre': 'Proteína', 'moneda': 'USD'}, 1);
  await LocalDb.instance.upsertMirror('suplementos', 22,
      {'id': 22, 'nombre': 'Creatina'}, 1);
  // Clientes.
  await LocalDb.instance.upsertMirror('clientes', 5, {'id': 5, 'nombre': 'Ana'}, 1);
  await LocalDb.instance.upsertMirror('clientes', 7, {'id': 7, 'nombre': 'Beto'}, 1);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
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
    await _cargarDatos();
  });

  test('A6c-05: clienteOFiado + predicado exacto = allMirror + predicado',
      () async {
    bool predicado(Map<String, dynamic> v) =>
        (v['cliente_id'] as num?)?.toInt() == 5 ||
        (v['fiado_cliente_id'] as num?)?.toInt() == 5;
    final nuevo = (await LocalDb.instance.ventasSuplementosClienteOFiado(5))
        .where(predicado)
        .toList();
    final viejo =
        (await LocalDb.instance.allMirror('ventas_suplementos'))
            .where(predicado)
            .toList();
    expect(_ids(nuevo), _ids(viejo));
    expect(_ids(nuevo), {1, 3, 4, 6});
  });

  test('A6c-07: fiadoCandidatas + esFiadoPendienteVenta = espejo + predicado',
      () async {
    final nuevo = (await LocalDb.instance.ventasFiadoCandidatas())
        .where(esFiadoPendienteVenta)
        .toList();
    final viejo =
        (await LocalDb.instance.allMirror('ventas_suplementos'))
            .where(esFiadoPendienteVenta)
            .toList();
    expect(_ids(nuevo), _ids(viejo));
    expect(_ids(nuevo), {3, 4, 6});
  });

  test('A6a-01: reservasDeCliente trae las del cliente (también textual)',
      () async {
    final nuevo = await LocalDb.instance.reservasDeCliente(5);
    expect(_ids(nuevo), {11, 13});
    // El precorte es un SUPERCONJUNTO: las filas con cliente_id
    // textual viajan para cualquier cliente y las juzga el
    // llamador (reservaVivaDeCliente, con su _entero). Tras el
    // filtro exacto, la paridad con el espejo entero se cumple.
    int? entero(dynamic v) =>
        (v as num?)?.toInt() ?? int.tryParse('${v ?? ''}');
    final otras = (await LocalDb.instance.reservasDeCliente(7))
        .where((r) => entero(r['cliente_id']) == 7)
        .toList();
    expect(_ids(otras), {12});
    final viejas = (await LocalDb.instance.allMirror('reservas'))
        .where((r) => entero(r['cliente_id']) == 7)
        .toList();
    expect(_ids(otras), _ids(viejas));
  });

  test('A6a-01: mirrorPorIdsCompleto = allMirror en forma y contenido',
      () async {
    final nuevo =
        await LocalDb.instance.mirrorPorIdsCompleto('suplementos', [21]);
    final viejo = (await LocalDb.instance.allMirror('suplementos'))
        .where((s) => s['id'] == 21)
        .toList();
    expect(nuevo.length, 1);
    expect(nuevo.single, viejo.single);
    expect(await LocalDb.instance.mirrorPorIdsCompleto('clientes', []),
        isEmpty);
  });
}
