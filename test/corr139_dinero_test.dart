/// corr139-dinero — correcciones adjudicadas de la oleada
/// Gestión 1.39, zona DINERO/CAJA:
///  nº5  G5-01: idsPendienteArqueo pasa su moneda al libro C1.
///  nº7  G5-02: el pendiente solo suma efectivo (ventas de
///       suplementos por transferencia fuera de los lectores).
///  nº8  G10-01: ventas de suplementos anuladas fuera del
///       pendiente a recoger y revalidadas en confirmarEntrega.
///  nº20 G10-08: cobradoAyer sin anulados; resumenSemanal con
///       suplementos.
///  nº24 G5-07: resumen mensual de diarios incluye días que
///       solo tienen diarios en cola.
/// Espejo sembrado por filas `data` JSON, BD ffi propia
/// (patrón de la casa, como argon_m1_01_pendiente_test).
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
  final dbPath = p.join(dir, 'test_corr139_dinero.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return await LocalDb.instance.db;
}

int _seq = 9100;

Future<void> _espejo(Database db, String tabla, int id,
    Map<String, dynamic> data,
    {Map<String, dynamic> cols = const {}}) async {
  await db.insert(tabla, {
    'id': id,
    'data': jsonEncode(data),
    'sync_seq': _seq++,
    ...cols,
  });
}

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

void main() {
  LocalDb.nombreArchivoDbForzado = 'test_corr139_dinero.db';
  const tid = 111;

  test('puros: anulada y transferencia de suplementos', () {
    expect(esVentaSuplementoAnulada({'anulada': 1}), isTrue);
    expect(esVentaSuplementoAnulada({'anulada': true}), isTrue);
    expect(esVentaSuplementoAnulada({'estado': 'anulada'}), isTrue);
    expect(esVentaSuplementoAnulada({'anulada': 0}), isFalse);
    expect(esVentaSuplementoAnulada({}), isFalse);
    expect(
        esVentaSuplementoTransferencia({'metodo': 'transferencia'}),
        isTrue);
    expect(esVentaSuplementoTransferencia({'metodo': 'efectivo'}),
        isFalse);
    expect(esVentaSuplementoTransferencia({}), isFalse);
  });

  test(
      'nº5 G5-01: idsPendienteArqueo en USD filtra contra el '
      'libro USD (y normaliza la moneda)', () async {
    final db = await _abrirDbVacia();
    // Venta USD 20 ya cubierta por una recogida USD del libro.
    await _espejo(db, 'ventas_suplementos', 20, {
      'id': 20,
      'registrado_por': tid,
      'precio': 20,
      'cantidad': 1,
      'total': 20,
      'moneda': 'USD',
      'metodo': 'efectivo',
      'entregado': 0,
    });
    // Venta USD 21 sin cubrir: sí debe ofrecerse.
    await _espejo(db, 'ventas_suplementos', 21, {
      'id': 21,
      'registrado_por': tid,
      'precio': 5,
      'cantidad': 1,
      'total': 5,
      'moneda': 'USD',
      'metodo': 'efectivo',
      'entregado': 0,
    });
    await db.insert('entregas_efectivo', {
      'op_uuid': 'corr-libro-usd',
      'entrenador_telegram_id': tid,
      'monto_entregado': 20,
      'moneda': 'USD',
      'fecha_habana': '2026-11-23',
      'autor_dueno_id': 735772141,
      'creada_ts': '2026-11-23T10:00:00-05:00',
      'op_ids_json': jsonEncode({
        'pagos': [],
        'pagos_diarios': [],
        'ventas_suplementos': [20],
        'servicio_ventas': [],
      }),
      'resto_sin_ids': 0,
    });
    // Moneda sin normalizar a propósito ('usd'): la función
    // debe tratarla como USD en su propio esUsd y en el libro.
    final ids = await idsPendienteArqueo(tid, moneda: 'usd');
    expect(ids['ventas_suplementos'], [21]);
  });

  test(
      'nº7/nº8 G5-02/G10-01: pendienteEntrega, pendienteArqueo, '
      'pendientePorEntrenador e idsPendienteArqueo excluyen '
      'ventas por transferencia y anuladas', () async {
    final db = await _abrirDbVacia();
    Future<void> venta(int id, Map<String, dynamic> extra) =>
        _espejo(db, 'ventas_suplementos', id, {
          'id': id,
          'registrado_por': tid,
          'precio': 1000,
          'cantidad': 1,
          'total': 1000,
          'moneda': 'CUP',
          'entregado': 0,
          ...extra,
        });
    await venta(30, {'metodo': 'efectivo'}); // única válida
    await venta(31, {'metodo': 'transferencia'});
    await venta(32, {'metodo': 'efectivo', 'anulada': 1});

    expect(await pendienteEntrega(tid), 1000);
    final arq = await pendienteArqueo(tid);
    expect(arq.cup, 1000);
    final ids = await idsPendienteArqueo(tid);
    expect(ids['ventas_suplementos'], [30]);
    final porEntrenador = await pendientePorEntrenador();
    final fila = porEntrenador.firstWhere((e) => e['id'] == tid);
    expect(fila['total'], 1000);
    final detalle = await detallePendienteEntrenador(tid);
    expect(
        detalle.where((d) => d['tipo'] == 'suplemento').length, 1);
    final plano = await pagosPendientesDetalle();
    expect(plano.where((d) => d['tipo'] == 'suplemento').length, 1);
  });

  test(
      'nº8 G10-01: confirmarEntregaPorIds revalida la anulación '
      'y no marca ni encola la venta anulada', () async {
    // confirmarEntregaPorIds lee AuthService().userId, que
    // exige Supabase inicializado (patrón de campo_122_test).
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
    final db = await _abrirDbVacia();
    await _espejo(db, 'ventas_suplementos', 40, {
      'id': 40,
      'registrado_por': tid,
      'precio': 500,
      'cantidad': 1,
      'total': 500,
      'moneda': 'CUP',
      'metodo': 'efectivo',
      'entregado': 0,
      'anulada': 1,
    });
    await _espejo(db, 'ventas_suplementos', 41, {
      'id': 41,
      'registrado_por': tid,
      'precio': 500,
      'cantidad': 1,
      'total': 500,
      'moneda': 'CUP',
      'metodo': 'efectivo',
      'entregado': 0,
    });
    final marcados = await confirmarEntregaPorIds(
      mensualIds: const [],
      diarioIds: const [],
      suplementoIds: const [40, 41],
      entrenadorNombre: 'Entrenador $tid',
      trainerTelegramId: tid,
    );
    expect(marcados['ventas_suplementos'], [41]);
    final filas = await LocalDb.instance.allMirror('ventas_suplementos');
    final v40 = filas.firstWhere((f) => f['id'] == 40);
    final v41 = filas.firstWhere((f) => f['id'] == 41);
    expect(v40['entregado'], 0);
    expect(v41['entregado'], 1);
    final ops = await db.query('ops_queue',
        where: "tipo = 'confirmar_entrega'");
    expect(ops.length, 1);
    final payload =
        jsonDecode(ops.first['payload'] as String) as Map<String, dynamic>;
    expect(payload['suplemento_ids'], [41]);
  });

  test(
      'nº20 G10-08: cobradoAyer excluye anulados y '
      'resumenSemanal incluye suplementos', () async {
    final db = await _abrirDbVacia();
    final ayer = _iso(ahoraHabana().subtract(const Duration(days: 1)));
    await _espejo(db, 'pagos', 50, {
      'id': 50,
      'cliente_id': 50,
      'fecha': ayer,
      'monto': 2000,
      'metodo': 'efectivo',
      'telegram_user_id': tid,
      'entregado': 1,
    }, cols: {
      'metodo': 'efectivo',
      'telegram_user_id': tid,
      'fecha': ayer,
    });
    await _espejo(db, 'pagos', 51, {
      'id': 51,
      'cliente_id': 51,
      'fecha': ayer,
      'monto': 2000,
      'metodo': 'efectivo',
      'telegram_user_id': tid,
      'entregado': 1,
      'anulado': 1,
    }, cols: {
      'metodo': 'efectivo',
      'telegram_user_id': tid,
      'fecha': ayer,
    });
    await _espejo(db, 'ventas_suplementos', 52, {
      'id': 52,
      'registrado_por': tid,
      'fecha': ayer,
      'precio': 700,
      'cantidad': 1,
      'total': 700,
      'moneda': 'CUP',
      'metodo': 'efectivo',
      'entregado': 1,
    });
    await _espejo(db, 'ventas_suplementos', 53, {
      'id': 53,
      'registrado_por': tid,
      'fecha': ayer,
      'precio': 900,
      'cantidad': 1,
      'total': 900,
      'moneda': 'CUP',
      'metodo': 'efectivo',
      'entregado': 1,
      'anulada': 1,
    });
    // Una venta de HOY (300) para la pata semanal: hoy siempre
    // cae dentro de la semana en curso, ayer no (si hoy es
    // lunes, ayer es de la semana anterior).
    await _espejo(db, 'ventas_suplementos', 54, {
      'id': 54,
      'registrado_por': tid,
      'fecha': _iso(ahoraHabana()),
      'precio': 300,
      'cantidad': 1,
      'total': 300,
      'moneda': 'CUP',
      'metodo': 'efectivo',
      'entregado': 1,
    });
    // Ayer: 2000 (pago vivo) + 700 (venta viva); ni el pago
    // anulado ni la venta anulada.
    expect(await cobradoAyer(), 2700);
    final sem = await resumenSemanal();
    expect((sem['cobrado'] as double) >= 300, isTrue);
  });

  test(
      'nº24 G5-07: resumenMensualDiarios incluye un día que '
      'solo tiene diarios en cola', () async {
    final db = await _abrirDbVacia();
    final hoy = ahoraHabana();
    final dia = _iso(DateTime(hoy.year, hoy.month, 15));
    await db.insert('ops_queue', {
      'op_uuid': 'corr-diario-cola',
      'tipo': 'pago_diario',
      'payload': jsonEncode({
        'fecha': dia,
        'turno': 'mañana',
        'cantidad': 2,
        'total': 400,
        'registrado_por': tid,
        'registrado_por_nombre': 'Entrenador $tid',
      }),
      'estado': 'pendiente',
      'creada_ts': '${dia}T09:00:00-05:00',
      'telegram_id': tid,
    });
    final res = await resumenMensualDiarios(hoy.year, hoy.month);
    expect((res['porDia'] as Map)[dia], 400);
    expect(res['total'], 400);
  });
}
