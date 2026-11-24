/// Gestión 1.39 · adjudicación Hydrogen H1/H2 (foto de
/// ingresos): cazadores de los hallazgos confirmados contra
/// el código y pines de lo refutado.
///
/// H1-01 ≡ H2-01 (PARCIAL):
///  - Pata REFUTADA (pin): el supuesto descuadre porMetodo —
///    porMetodo incluye las claves 'suplementos'/'servicios'
///    alimentadas por las MISMAS variables que porTipo
///    (regla D2: cada bloque suma la tarjeta del mes), así
///    que una venta en cola entra una vez en cada bloque.
///  - Pata CONFIRMADA (cazador): el bucle de delta de cola
///    de fotoIngresosDashboard NO filtraba las cuentas de
///    prueba (pruebaFoto) que los tres bucles de espejo sí
///    excluyen desde el nº 87: una venta de prueba en cola
///    contaba hoy en los desgloses y desaparecía mañana al
///    espejarse, sin que cambiara ningún dato real.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

int _seq = 88000;
int _opN = 0;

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

Future<void> _op(String tipo, Map<String, dynamic> payload) =>
    LocalDb.instance.queueOp(
      opUuid: 'hyd-op-${_opN++}',
      tipo: tipo,
      payload: payload,
    );

Future<Database> _dbLimpia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  for (final t in [
    'pagos',
    'pagos_diarios',
    'ventas_suplementos',
    'servicio_ventas',
    'clientes',
    'gastos',
    'ops_queue',
  ]) {
    await db.delete(t);
  }
  return db;
}

String get _hoy => hoyHabanaIso();

Future<void> _cliente(Database db, int id, Map<String, dynamic> data) =>
    _espejo(db, 'clientes', id, {'id': id, 'estado': 'activo', ...data});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
  });

  test('H1-01 pin (pata refutada): con ventas de un cliente '
      'normal aún en cola, AMBOS desgloses suman el mes — '
      'no hay descuadre porMetodo', () async {
    final db = await _dbLimpia();
    await _cliente(db, 7, {'nombre': 'Normal'});
    await _espejo(db, 'pagos', 1, {
      'id': 1,
      'cliente_id': 7,
      'fecha': _hoy,
      'monto': 1000,
      'metodo': 'efectivo',
      'entregado': 0,
      'telegram_user_id': 111,
    }, cols: {
      'fecha': _hoy,
      'cliente_id': 7,
      'telegram_user_id': 111,
      'metodo': 'efectivo',
    });
    await _op('venta_suplemento', {
      'cliente_id': 7,
      'cantidad': 1,
      'precio': 2500,
      'metodo': 'transferencia',
      'fecha': _hoy,
    });
    await _op('venta_servicio', {
      'cliente_id': 7,
      'cantidad': 1,
      'precio_unitario': 600,
      'fecha': _hoy,
    });
    final foto = await fotoIngresosDashboard();
    expect(foto.mes, 4100);
    expect(foto.porTipo['suplementos'], 2500);
    expect(foto.porTipo['servicios'], 600);
    expect(foto.porMetodo['suplementos'], 2500,
        reason: 'porMetodo trae la MISMA variable supMes que '
            'porTipo: la venta en cola entra en ambos bloques');
    expect(foto.porMetodo['servicios'], 600);
    expect(foto.porMetodo.values.fold<double>(0, (a, b) => a + b),
        foto.mes,
        reason: 'regla D2: el bloque por método suma el mes');
    expect(foto.porTipo.values.fold<double>(0, (a, b) => a + b),
        foto.mes,
        reason: 'regla D2: el bloque por tipo suma el mes');
  });

  test('H1-01 cazador: las ops de hoy de una cuenta de '
      'prueba NO entran en los desgloses por la cola', () async {
    final db = await _dbLimpia();
    await _cliente(db, 239, {
      'nombre': 'Banco de Pruebas',
      'telefono': '50000000',
    });
    await _op('venta_suplemento', {
      'cliente_id': 239,
      'cantidad': 1,
      'precio': 2500,
      'metodo': 'efectivo',
      'fecha': _hoy,
    });
    await _op('venta_servicio', {
      'cliente_id': 239,
      'cantidad': 1,
      'precio_unitario': 600,
      'fecha': _hoy,
    });
    await _op('pago_mensual', {
      'cliente_id': 239,
      'monto': 2000,
      'metodo': 'efectivo',
      'fecha': _hoy,
    });
    final foto = await fotoIngresosDashboard();
    expect(foto.porTipo['suplementos'], 0,
        reason: 'el espejo excluye la venta de prueba (nº 87); '
            'la cola no puede reabrirle la puerta al desglose');
    expect(foto.porTipo['servicios'], 0);
    expect(foto.porTipo['mensual'], 0);
    expect(foto.porMetodo['efectivo'], 0);
    expect(foto.porMetodo['suplementos'], 0);
    expect(foto.porMetodo['servicios'], 0);
  });
}
