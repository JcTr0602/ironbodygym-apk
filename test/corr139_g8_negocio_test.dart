/// 1.39 G8-03 (consolidado nº11, dinero): historialTurno,
/// ultimaEntregaConfirmada y detallePendiente cuadran con el
/// resto de lectores: Casa/cortesías fuera de las
/// mensualidades, entrega = solo efectivo entregado no
/// anulado, y servicios/suplementos netos de reversiones.
/// Las VENTAS a Casa SÍ suman (rectificación 2026-11-23):
/// solo se excluye la mensualidad de Casa.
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

int _seq = 4200;

Future<void> _espejo(
    Database db, String tabla, int id, Map<String, dynamic> data,
    {Map<String, Object?>? cols}) async {
  await db.insert(tabla, {
    'id': id,
    'data': jsonEncode(data),
    'sync_seq': _seq++,
    if (cols != null) ...cols,
  });
}

Future<void> _init() async {
  SharedPreferences.setMockInitialValues({});
  await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
}

String get _hoy => hoyHabanaIso();
const _tid = 555;

Future<void> _clienteCasa(Database db) async {
  await _espejo(db, 'clientes', 90, {
    'id': 90,
    'nombre': 'Casa Uno',
    'cuenta_casa': 1,
  }, cols: {'cuenta_casa': 1});
  await _espejo(db, 'clientes', 91, {
    'id': 91,
    'nombre': 'Cliente Real',
  });
}

Future<void> _pago(Database db, int id, Map<String, dynamic> extra) async {
  final base = <String, dynamic>{
    'id': id,
    'cliente_id': 91,
    'fecha': _hoy,
    'monto': 2000,
    'metodo': 'efectivo',
    'telegram_user_id': _tid,
    'entregado': 0,
    ...extra,
  };
  await _espejo(db, 'pagos', id, base, cols: {
    'metodo': '${base['metodo']}',
    'telegram_user_id': _tid,
    'fecha': _hoy,
    'cliente_id': base['cliente_id'],
  });
}

void main() {
  test('historialTurno: Casa y cortesía fuera; venta a Casa dentro',
      () async {
    await _init();
    final db = await _abrirDbVacia();
    await _clienteCasa(db);
    await _pago(db, 1, {});
    await _pago(db, 2, {'cliente_id': 90, 'monto': 9000});
    await _pago(db, 3, {'metodo': 'cortesia', 'monto': 7000});
    // Venta de suplemento a la Casa: SÍ cobra y SÍ suma.
    await _espejo(db, 'ventas_suplementos', 5, {
      'id': 5,
      'registrado_por': _tid,
      'fecha': _hoy,
      'total': 500,
      'moneda': 'CUP',
      'entregado': 0,
    }, cols: {'moneda': 'CUP'});
    final hist = await historialTurno(_tid);
    final hoy = hist.where((e) => e['fecha'] == _hoy).toList();
    expect(hoy, hasLength(1));
    expect(hoy.single['cobrado'], 2500.0,
        reason: '2000 del pago real + 500 de la venta a Casa; '
            'fuera los 9000 de mensualidad Casa y la cortesía');
    await db.close();
  });

  test('ultimaEntregaConfirmada: ignora transferencia, anulado y Casa',
      () async {
    await _init();
    final db = await _abrirDbVacia();
    await _clienteCasa(db);
    await _pago(db, 1, {'entregado': 1, 'monto': 2000});
    await _pago(db, 2, {
      'entregado': 1,
      'monto': 9999,
      'metodo': 'transferencia',
      'fecha': '$_hoy 23:59',
    });
    await _pago(db, 3, {
      'entregado': 1,
      'monto': 8888,
      'cliente_id': 90,
      'fecha': '$_hoy 23:58',
    });
    final u = await ultimaEntregaConfirmada(_tid);
    expect(u, isNotNull);
    expect(u!['monto'], 2000.0);
    await db.close();
  });

  test('detallePendiente: Casa fuera de mensualidades; servicio '
      'reversado y suplemento anulado fuera', () async {
    await _init();
    final db = await _abrirDbVacia();
    await _clienteCasa(db);
    await _pago(db, 1, {});
    await _pago(db, 2, {'cliente_id': 90, 'monto': 9000});
    // Servicio vendido y su reverso espejado: neto cero.
    await _espejo(db, 'servicio_ventas', 7, {
      'id': 7,
      'responsable_efectivo_id': _tid,
      'registrado_por': _tid,
      'metodo': 'efectivo',
      'precio_unitario': 300,
      'cantidad': 1,
      'fecha': _hoy,
      'entregado': 0,
    });
    await _espejo(db, 'servicio_ventas', 8, {
      'id': 8,
      'responsable_efectivo_id': _tid,
      'registrado_por': _tid,
      'metodo': 'efectivo',
      'precio_unitario': 300,
      'cantidad': 1,
      'fecha': _hoy,
      'entregado': 0,
      'reverso_de': 7,
    });
    // Suplemento anulado: no es pendiente.
    await _espejo(db, 'ventas_suplementos', 9, {
      'id': 9,
      'registrado_por': _tid,
      'fecha': _hoy,
      'total': 400,
      'moneda': 'CUP',
      'entregado': 0,
      'anulada': 1,
    }, cols: {'moneda': 'CUP'});
    final (mens, _, servs, sups) = await detallePendiente(_tid);
    expect(mens.map((e) => e['id']), [1],
        reason: 'la mensualidad de Casa (id 2) no es pendiente');
    expect(servs, isEmpty,
        reason: 'el servicio reversado no es pendiente');
    expect(sups, isEmpty,
        reason: 'el suplemento anulado no es pendiente');
    await db.close();
  });
}
