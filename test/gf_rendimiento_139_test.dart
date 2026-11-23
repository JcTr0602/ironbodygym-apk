/// Gestión 1.39 · Carril G-F (rendimiento y escala):
/// comportamiento de las lecturas indexadas/por ventana.
///
/// - G-F-01: entregadoHoy() lee pagos por la columna
///   `entregado_dia` (v78) y conserva el criterio exacto:
///   suma solo lo entregado HOY (día Habana), incluidas las
///   filas con la columna aún en NULL (fallback).
/// - G-F-03: ingresosPorDia con ventana lee las ventas de
///   servicio por ventana pero el neteo de reversos sigue
///   siendo GLOBAL (un original de la ventana revertido
///   fuera de ella no suma); ingresosMes igual por su mes.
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

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  LocalDb.nombreArchivoDbForzado = 'test_gf_rendimiento_139.db';
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_gf_rendimiento_139.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  return await LocalDb.instance.db;
}

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

Future<void> _pago(Database db,
    {required int id,
    required String fecha,
    required double monto,
    String? entregadoTs,
    String? entregadoDia}) async {
  await db.insert('pagos', {
    'id': id,
    'data': jsonEncode({
      'id': id,
      'cliente_id': 11,
      'fecha': fecha,
      'monto': monto,
      'metodo': 'efectivo',
      'telegram_user_id': 111,
      if (entregadoTs != null) 'entregado_ts': entregadoTs,
    }),
    'sync_seq': 200 + id,
    'fecha': fecha,
    'cliente_id': 11,
    'telegram_user_id': 111,
    'metodo': 'efectivo',
    'entregado_dia': entregadoDia,
  });
}

Future<void> _ventaServicio(Database db,
    {required int id,
    required String fecha,
    required double precio,
    int cantidad = 1,
    int? reversoDe}) async {
  await db.insert('servicio_ventas', {
    'id': id,
    'data': jsonEncode({
      'id': id,
      'fecha': fecha,
      'precio_unitario': precio,
      'cantidad': cantidad,
      'metodo': 'efectivo',
      if (reversoDe != null) 'reverso_de': reversoDe,
    }),
    'sync_seq': 400 + id,
    'fecha': fecha,
    'metodo': 'efectivo',
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('G-F-01 entregadoHoy: por columna, con fallback NULL', () async {
    final db = await _abrirDbVacia();
    final hoy = _iso(ahoraHabana());
    final ayer = _iso(ahoraHabana().subtract(const Duration(days: 1)));
    // Entregado hoy, columna poblada (15:00Z = 10:00 Habana).
    await _pago(db,
        id: 1,
        fecha: hoy,
        monto: 2000,
        entregadoTs: '${hoy}T15:00:00Z',
        entregadoDia: hoy);
    // Entregado hoy pero columna aún NULL (fila legada):
    // el fallback la trae y el filtro fino la cuenta.
    await _pago(db,
        id: 2, fecha: hoy, monto: 500, entregadoTs: '${hoy}T16:00:00Z');
    // Entregado ayer: fuera.
    await _pago(db,
        id: 3,
        fecha: ayer,
        monto: 900,
        entregadoTs: '${ayer}T15:00:00Z',
        entregadoDia: ayer);
    // Sin marca de entrega: fuera.
    await _pago(db, id: 4, fecha: hoy, monto: 700);

    expect(await entregadoHoy(), 2500);
    final leidos = await LocalDb.instance.pagosEntregadosEnDia(hoy);
    // La lectura indexada trae las de hoy + las de columna
    // NULL (2, 4 y la 1); NO trae la de ayer (columna = ayer).
    expect(leidos.map((e) => e['id']).toSet(), {1, 2, 4});
  });

  test('G-F-03 ingresosPorDia con ventana: neteo global', () async {
    final db = await _abrirDbVacia();
    final hoy = ahoraHabana();
    final dia = _iso(DateTime(hoy.year, hoy.month, 15));
    final fuera = _iso(DateTime(hoy.year, hoy.month, 20));
    // Venta del día 15: suma 100.
    await _ventaServicio(db, id: 1, fecha: dia, precio: 100);
    // Original del día 15 revertido el día 20 (fuera de la
    // ventana de un día): NO suma, aunque su reverso no se
    // lea dentro de la ventana.
    await _ventaServicio(db, id: 2, fecha: dia, precio: 300);
    await _ventaServicio(db, id: 3, fecha: fuera, precio: -300, reversoDe: 2);
    // Venta fuera de la ventana: no entra en el día 15.
    await _ventaServicio(db, id: 4, fecha: fuera, precio: 50);

    final porDia = await ingresosPorDia(desdeIso: dia, hastaIso: dia);
    expect(porDia[dia], 100);
    expect(
        await LocalDb.instance.idsOriginalesReversadasServicioVentas(),
        {2});
  });

  test('G-F-03 ingresosMes: servicios del mes por ventana', () async {
    final db = await _abrirDbVacia();
    final hoy = ahoraHabana();
    final pref =
        '${hoy.year.toString().padLeft(4, '0')}-${hoy.month.toString().padLeft(2, '0')}';
    final diaMes = '$pref-10';
    final mesPasado = _iso(DateTime(hoy.year, hoy.month - 1, 10));
    await _ventaServicio(db, id: 1, fecha: diaMes, precio: 200);
    await _ventaServicio(db, id: 2, fecha: mesPasado, precio: 999);
    expect(await ingresosMes(), 200);
  });
}
