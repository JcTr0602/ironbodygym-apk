/// 1.39 (Argón M1-01, BLOQUEANTE): el agregado «Por
/// recoger» (pendienteRecoger / pendienteRecogerUsd)
/// sumaba en bruto los totales por entrenador, y el saldo
/// NEGATIVO de uno (recogida anticipada sin aplicar)
/// descontaba el efectivo real pendiente de otro: con un
/// entrenador en -3.000 y otro con 4.000 en la mano, la
/// principal enseñaba 1.000 — y con el negativo mayor que
/// el positivo, el módulo desaparecía con dinero en la
/// calle. La corrección pone PISO 0 por entrenador solo
/// en el agregado (como ya hacían pendienteEntrega y el
/// agregado de arqueo); el DETALLE por persona conserva
/// los negativos a propósito (Panel Terra #4: es
/// información — «Recogido sin aplicar»).
///
/// Espejo sembrado por filas `data` JSON + libro C1
/// local, BD ffi propia (patrón de la casa).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'test_argon_m1_01_test.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return await LocalDb.instance.db;
}

int _seq = 7700;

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

void main() {
  LocalDb.nombreArchivoDbForzado = 'test_argon_m1_01_test.db';

  test(
      'M1-01: el negativo de un entrenador no descuenta el '
      'pendiente del otro (CUP y USD); el detalle lo conserva',
      () async {
    final db = await _abrirDbVacia();
    const tidPos = 111; // tiene efectivo en la mano
    const tidNeg = 222; // recogida anticipada sin aplicar

    // Positivo: pago en efectivo de 4.000 sin entregar.
    await _espejo(db, 'pagos', 10, {
      'id': 10,
      'cliente_id': 10,
      'fecha': '2026-11-23',
      'monto': 4000,
      'metodo': 'efectivo',
      'telegram_user_id': tidPos,
      'registrado_por': 'Entrenador $tidPos',
      'entregado': 0,
    }, cols: {'metodo': 'efectivo', 'telegram_user_id': tidPos});
    // Positivo: venta en USD de 20 sin entregar.
    await _espejo(db, 'ventas_suplementos', 20, {
      'id': 20,
      'registrado_por': tidPos,
      'registrado_por_nombre': 'Entrenador $tidPos',
      'precio': 20,
      'cantidad': 1,
      'total': 20,
      'moneda': 'USD',
      'metodo': 'efectivo',
      'entregado': 0,
    });

    // Negativo (la forma real del caso Duany): el
    // entrenador SÍ tiene ítems —un pago de 1.000 y una
    // venta USD de 5— pero la recogida anticipada (libro
    // C1 local) los supera: 4.000 CUP (1.000 de ids +
    // 3.000 de resto sin ids, cobros que aún no suben) y
    // 20 USD (5 de ids + 15 de resto). Su saldo queda en
    // -3.000 CUP y -15 USD.
    await _espejo(db, 'pagos', 11, {
      'id': 11,
      'cliente_id': 11,
      'fecha': '2026-11-23',
      'monto': 1000,
      'metodo': 'efectivo',
      'telegram_user_id': tidNeg,
      'registrado_por': 'Entrenador $tidNeg',
      'entregado': 0,
    }, cols: {'metodo': 'efectivo', 'telegram_user_id': tidNeg});
    await _espejo(db, 'ventas_suplementos', 21, {
      'id': 21,
      'registrado_por': tidNeg,
      'registrado_por_nombre': 'Entrenador $tidNeg',
      'precio': 5,
      'cantidad': 1,
      'total': 5,
      'moneda': 'USD',
      'metodo': 'efectivo',
      'entregado': 0,
    });
    await db.insert('entregas_efectivo', {
      'op_uuid': 'm1-c1-cup',
      'entrenador_telegram_id': tidNeg,
      'monto_entregado': 4000,
      'fecha_habana': '2026-11-23',
      'autor_dueno_id': 735772141,
      'creada_ts': '2026-11-23T10:00:00-05:00',
      'op_ids_json': jsonEncode({
        'pagos': [11],
        'pagos_diarios': [],
        'ventas_suplementos': [],
        'servicio_ventas': [],
      }),
      'resto_sin_ids': 3000,
    });
    await db.insert('entregas_efectivo', {
      'op_uuid': 'm1-c1-usd',
      'entrenador_telegram_id': tidNeg,
      'monto_entregado': 20,
      'moneda': 'USD',
      'fecha_habana': '2026-11-23',
      'autor_dueno_id': 735772141,
      'creada_ts': '2026-11-23T10:05:00-05:00',
      'op_ids_json': jsonEncode({
        'pagos': [],
        'pagos_diarios': [],
        'ventas_suplementos': [21],
        'servicio_ventas': [],
      }),
      'resto_sin_ids': 15,
    });

    final detalle = await pendientePorEntrenador();
    final porTid = {
      for (final e in detalle) (e['id'] as num).toInt(): e,
    };
    // El detalle CONSERVA ambos saldos, negativo incluido.
    expect(porTid[tidPos]?['total'], 4000);
    expect(porTid[tidPos]?['total_usd'], 20);
    expect(porTid[tidNeg]?['total'], -3000,
        reason: 'el detalle por persona no se toca: el '
            'negativo es información (recogido sin aplicar)');
    expect(porTid[tidNeg]?['total_usd'], -15);

    // El AGREGADO: piso 0 por entrenador. En la base
    // devolvía 1.000 CUP y 5 USD (la resta en bruto).
    expect(await pendienteRecoger(), 4000,
        reason: 'el negativo ajeno no descuenta el '
            'efectivo que el otro entrenador tiene en mano');
    expect(await pendienteRecogerUsd(), 20);

    await db.close();
  });

  test(
      'M1-05: conteoActivosCobrables excluye cuentas de '
      'prueba y Cuentas a la Casa del denominador', () {
    final activos = <Map<String, dynamic>>[
      {'id': 150, 'telefono': '53150150'},
      {'id': 151, 'telefono': '53150151', 'cuenta_casa': 0},
      // Prueba por id (238/239/241), teléfono normal.
      {'id': 238, 'telefono': '58662965'},
      {'id': 241, 'telefono': '50000001'},
      // Prueba por rango de teléfono de banco.
      {'id': 300, 'telefono': '50000010'},
      {'id': 301, 'movil': '51000037'},
      // Cuenta a la Casa (nunca paga mensualidad).
      {'id': 205, 'telefono': '58191577', 'cuenta_casa': 1},
      {'id': 198, 'telefono': '53150198', 'cuenta_casa': true},
    ];
    expect(conteoActivosCobrables(activos), 2,
        reason: 'solo los dos clientes reales y cobrables');
    expect(conteoActivosCobrables(const []), 0);
  });
}
