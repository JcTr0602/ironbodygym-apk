/// Gestión 1.45 · GASTOS-AVISO-RENTA (a): la proyección
/// de gastos pendientes conserva categoría, método y
/// nota.
///
/// El defecto (caza de Jc sobre la 1.44): `_gastosPendientes`
/// fusionaba cola y espejo construyendo mapas solo con
/// id/fecha/concepto/monto. La fila de un gasto recién
/// registrado (aún sin bajar el espejo) se pintaba
/// «Otros · Efectivo» aunque el payload llevara su
/// categoría, y el aviso de fijos — que busca
/// categoria == 'Renta' sobre la lista fusionada — no
/// veía la renta recién asentada y seguía avisando.
///
/// Contrato que se fija: la fila pendiente que devuelve
/// gastosTodos() trae categoria/metodo/nota del payload
/// de su op, con pendiente_sync en 1.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtFalso(String email, int telegramId) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000dd',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesionDueno() async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso('jctr0602@ironbody.gym', 735772141),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000dd',
      'aud': 'authenticated',
      'email': 'jctr0602@ironbody.gym',
      'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  try {
    await File(p.join(dir, 'ironbody.db')).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  await db.delete('gastos');
  await db.delete('ops_queue');
  await db.delete('meta', where: 'k = ?', whereArgs: ['usuarios_apk']);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  test(
      'la fila pendiente conserva categoria, metodo y nota '
      'del payload de su op', () async {
    await _bdVacia();
    final db = await LocalDb.instance.db;
    // La op tal como la encola agregarGastoFlow: el
    // payload lleva los seis campos del gasto.
    await db.insert('ops_queue', {
      'op_uuid': 'op-gasto-renta-145',
      'tipo': 'gasto',
      'payload': jsonEncode({
        'fecha': '2026-12-01',
        'concepto': 'Pago del Local',
        'monto': 40000,
        'categoria': 'Renta',
        'metodo': 'transferencia',
        'nota': 'local de Gutierrez',
      }),
      'estado': 'pendiente',
      'creada_ts': '2026-12-01T08:00:00.000-05:00',
      'telegram_id': 735772141,
    });
    await _fijarSesionDueno();

    final todos = await gastosTodos();
    final fila = todos.singleWhere(
        (g) => g['concepto'] == 'Pago del Local');
    expect(fila['pendiente_sync'], 1);
    expect(fila['categoria'], 'Renta',
        reason: 'sin la categoría proyectada, el aviso '
            'de fijos no ve la renta recién registrada');
    expect(fila['metodo'], 'transferencia');
    expect(fila['nota'], 'local de Gutierrez');
  });
}
