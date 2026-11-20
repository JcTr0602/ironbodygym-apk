/// Yunque Exhaustivo 1.37 · X3-02 (MEDIA): el cliente que
/// NUNCA pagó (`pagado_hasta == null`) es «atrasado» en
/// Listas/Home/Directorio (`atrasados(masDe30: false)` lo
/// incluye) pero la base lo excluía de `morosos()` y de
/// `resumenActivosMorosos()`: el Dashboard lo contaba como
/// «al día» (`alDia = activos − morosos`) el mismo día en
/// que Listas lo enseñaba atrasado. Criterio unificado: el
/// nunca-pagado cuenta como moroso en las tres funciones.
///
/// La Cuenta a la Casa con `pagado_hasta` NULL sigue FUERA
/// (no debe nada): la exclusión de Casa precede al predicado.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

int _seq = 9300;

Future<void> _cliente(Database db, int id, String nombre, String? ph,
    {bool casa = false}) async {
  await db.insert('clientes', {
    'id': id,
    'data': jsonEncode({
      'id': id,
      'nombre': nombre,
      'telefono': '581900$id',
      'estado': 'activo',
      'pagado_hasta': ph,
      if (casa) 'cuenta_casa': 1,
    }),
    'sync_seq': _seq++,
  });
}

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

List<int> _ids(List<Map<String, dynamic>> filas) =>
    [for (final f in filas) (f['id'] as num).toInt()];

void main() {
  test(
      'X3-02: el nunca-pagado cuenta igual en atrasados, morosos '
      'y resumenActivosMorosos', () async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      anonKey: 'dummy',
    );
    final db = await _abrirDbVacia();
    final hoy = DateTime.parse(hoyHabanaIso());
    String hace(int d) => _iso(hoy.subtract(Duration(days: d)));
    String en(int d) => _iso(hoy.add(Duration(days: d)));

    // 41: nunca pagó (pagado_hasta NULL).
    await _cliente(db, 41, 'Nunca Pago', null);
    // 42: vencido con fecha (hace 5 días).
    await _cliente(db, 42, 'Vencido Con Fecha', hace(5));
    // 43: al día (vence en 5 días).
    await _cliente(db, 43, 'Al Dia', en(5));
    // 44: Cuenta a la Casa sin pagado_hasta: NO es morosa
    // (no debe nada) aunque su fecha sea NULL.
    await _cliente(db, 44, 'Casa Sin Fecha', null, casa: true);

    // La superficie que ya lo contaba: atrasados lo incluye.
    final atr = _ids(await atrasados(masDe30: false));
    expect(atr, containsAll(<int>[41, 42]));
    expect(atr, isNot(contains(44)));

    // X3-02: morosos() cuenta al nunca-pagado (41) además del
    // vencido con fecha (42); la Casa (44) sigue fuera.
    expect(await morosos(), 2,
        reason: 'morosos = vencido con fecha + nunca-pagado; '
            'la Casa sin fecha no cuenta');

    // Y resumenActivosMorosos (Admin) dice lo mismo que
    // morosos() sobre la misma foto del padrón.
    final resumen = await resumenActivosMorosos();
    expect(resumen.activos, 4);
    expect(resumen.morosos, 2,
        reason: 'el resumen de Admin y morosos() del Dashboard '
            'comparten el predicado unificado');
  });
}
