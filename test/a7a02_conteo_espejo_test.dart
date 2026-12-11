/// 1.49 (A7a-02): contarMirrorPorCampo cuenta en SQL lo
/// mismo que el escaneo allMirror + where de siempre.
///
/// - reservas: igualdad cruda sobre el mapa (sin estado
///   ⇒ no cuenta), el criterio que el buzón del dueño
///   usaba sobre allMirror('reservas').
/// - solicitudes_adelanto: con nuloEsValor, el campo
///   ausente o null cuenta como el valor — la tolerancia
///   de SolicitudAdelanto.fromMirror (sin estado ⇒
///   'pendiente'), que es lo que el buzón contaba sobre
///   todasParaDueno().
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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
  test('reservas: el conteo SQL iguala al escaneo de siempre', () async {
    await _abrirDbVacia();
    final db = LocalDb.instance;
    await db.upsertMirror('reservas', 1, {'estado': 'solicitada'}, 101);
    await db.upsertMirror('reservas', 2, {'estado': 'solicitada'}, 102);
    await db.upsertMirror('reservas', 3, {'estado': 'confirmada'}, 103);
    await db.upsertMirror('reservas', 4, {'producto': 'sin estado'}, 104);
    await db.upsertMirror('reservas', 5, {'estado': null}, 105);

    final escaneo = (await db.allMirror('reservas'))
        .where((r) => r['estado'] == 'solicitada')
        .length;
    final conteo =
        await db.contarMirrorPorCampo('reservas', 'estado', 'solicitada');
    expect(escaneo, 2);
    expect(conteo, escaneo);
  });

  test('adelantos: sin estado cuenta como pendiente, como fromMirror',
      () async {
    await _abrirDbVacia();
    final db = LocalDb.instance;
    await db.upsertMirror('solicitudes_adelanto', 1, {'estado': 'pendiente'}, 106);
    await db.upsertMirror('solicitudes_adelanto', 2, {'estado': 'aprobado'}, 107);
    await db.upsertMirror('solicitudes_adelanto', 3, {'monto': 500}, 108);
    await db.upsertMirror('solicitudes_adelanto', 4, {'estado': null}, 109);

    // El criterio viejo: fromMirror pone 'pendiente' por
    // defecto cuando el estado falta o es null.
    final escaneo = (await db.allMirror('solicitudes_adelanto'))
        .where((m) => '${m['estado'] ?? 'pendiente'}' == 'pendiente')
        .length;
    final conteo = await db.contarMirrorPorCampo(
        'solicitudes_adelanto', 'estado', 'pendiente',
        nuloEsValor: true);
    expect(escaneo, 3);
    expect(conteo, escaneo);

    // Sin la tolerancia, solo cuenta el pendiente explícito.
    final estricto = await db.contarMirrorPorCampo(
        'solicitudes_adelanto', 'estado', 'pendiente');
    expect(estricto, 1);
  });
}
