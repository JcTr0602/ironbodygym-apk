/// Yunque de cambios 1.36 · C1-01/C1-02 — los contadores del
/// día deben aplicar el mismo estándar que `miTurnoHoy` tras
/// ARG136-03 (cuya nota dejó esta alineación pendiente y cuyo
/// comentario afirmaba, sin ser cierto, que
/// `cobradoHoyPorMetodo` ya excluía la Casa):
///
/// - C1-02: `cobradoHoyPorMetodo` suma en su bucle de pagos
///   los pagos de Cuentas a la Casa (miTurnoHoy los excluye
///   con `_esPagoCasa`): el desglose Ef./Transf. de Mi Día se
///   infla frente al «Cobrado hoy» de la misma pantalla.
/// - C1-01a: `conteoPagosDia` (el pagos_count del cierre)
///   tampoco excluye la Casa en su bucle de pagos.
/// - C1-01b: `conteoPagosDia` filtra las ops pendientes solo
///   por autor: una venta_servicio del dueño «a nombre de»
///   un entrenador (responsable_efectivo_id = entrenador)
///   no le cuenta a nadie, mientras miTurnoHoy sí la suma
///   al turno del responsable (desvío 1.15 V6 / ARG136-03b).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _tid = 111; // entrenador del turno
const _tidDueno = 735772141; // dueño, autor de la venta a nombre de

Future<void> _semillaPagos() async {
  final hoy = hoyHabanaIso();
  final db = LocalDb.instance;
  await db.upsertMirror('clientes', 7,
      {'id': 7, 'nombre': 'Casa Siete', 'cuenta_casa': 1}, 1);
  await db.upsertMirror('clientes', 8,
      {'id': 8, 'nombre': 'Normal Ocho', 'cuenta_casa': 0}, 2);
  // Pago normal cobrado por el entrenador: cuenta y suma.
  await db.upsertMirror('pagos', 1, {
    'id': 1,
    'cliente_id': 8,
    'monto': 2000,
    'fecha': hoy,
    'metodo': 'efectivo',
    'telegram_user_id': _tid,
    'entregado': 1,
  }, 3);
  // Pago de la Casa registrado por el entrenador: no es
  // cobrado del turno ni operación de su cierre.
  await db.upsertMirror('pagos', 2, {
    'id': 2,
    'cliente_id': 7,
    'monto': 2000,
    'fecha': hoy,
    'metodo': 'efectivo',
    'telegram_user_id': _tid,
    'entregado': 1,
  }, 4);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  });

  setUp(() async {
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  test('C1-02: cobradoHoyPorMetodo no suma el pago de la Casa',
      () async {
    await _semillaPagos();
    final porMetodo = await cobradoHoyPorMetodo(soloTelegramId: _tid);
    expect(porMetodo['efectivo'], 2000,
        reason: 'solo el pago del cliente normal es cobrado '
            'del día; la Casa queda fuera, como en miTurnoHoy');
    expect(porMetodo['transferencia'], 0);
    // Control: miTurnoHoy ya lo hacía bien.
    final (cobrado, _) = await miTurnoHoy(_tid);
    expect(cobrado, 2000);
  });

  test('C1-01a: conteoPagosDia no cuenta el pago de la Casa',
      () async {
    await _semillaPagos();
    expect(await conteoPagosDia(_tid), 1,
        reason: 'el pagos_count del cierre cuenta las '
            'operaciones del entrenador: la de la Casa no es '
            'una de ellas');
  });

  test('C1-01b: conteoPagosDia atribuye la venta_servicio al '
      'responsable del efectivo, no al autor', () async {
    final hoy = hoyHabanaIso();
    final d = await LocalDb.instance.db;
    await d.insert('ops_queue', {
      'op_uuid': 'op-vs-dueno-conteo',
      'tipo': 'venta_servicio',
      'payload': jsonEncode({
        'tipo': 'dosis_sin_agua',
        'cantidad': 1,
        'precio_unitario': 600,
        'metodo': 'efectivo',
        'fecha': hoy,
        'responsable_efectivo_id': _tid,
      }),
      'estado': 'pendiente',
      'creada_ts': isoHabana(ahoraHabana()),
      'telegram_id': _tidDueno,
    });

    expect(await conteoPagosDia(_tid), 1,
        reason: 'la operación es del turno del responsable '
            'del efectivo (mismo desvío que miTurnoHoy)');
    expect(await conteoPagosDia(_tidDueno), 0,
        reason: 'el autor no se la cuenta dos veces: es del '
            'responsable');
  });
}
