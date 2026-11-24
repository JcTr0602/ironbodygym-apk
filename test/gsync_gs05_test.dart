/// Tests 1.39 (Argón GSYNC-TOTAL GS-05, pata 2) — llaves
/// base de la fusión F18 acotadas por tipo de op viva.
///
/// El defecto: `_fusionarOptimistaF18` copiaba
/// `pagado_hasta`/`ultimo_pago_op_uuid` (clientes) y
/// `anulado` (pagos) desde el espejo local para CUALQUIER
/// op viva de la entidad. Escenario determinista: Duany con
/// un editar_cliente vivo sin conexión + Gabriel cobra y
/// sincroniza → la bajada de Duany fusionaba el pagado_hasta
/// VIEJO local sobre el nuevo del servidor, y el manifiesto
/// no rescata clientes (h NULL): divergencia de dinero
/// permanente hasta resync por huella.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _bdVacia() async {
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

Future<void> _sembrarCliente(int id, Map<String, dynamic> data) async {
  final db = await LocalDb.instance.db;
  await db.insert('clientes', {
    'id': id,
    'data': jsonEncode(data),
    'sync_seq': 1,
  });
}

Future<void> _sembrarPago(int id, Map<String, dynamic> data) async {
  final db = await LocalDb.instance.db;
  await db.insert('pagos', {
    'id': id,
    'data': jsonEncode(data),
    'sync_seq': 1,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('GS-05: editar_cliente vivo NO pisa el pagado_hasta '
      'nuevo del servidor con el viejo local', () async {
    await _bdVacia();
    await _sembrarCliente(7, {
      'id': 7,
      'nombre': 'Cliente Siete',
      'pagado_hasta': '2026-11-01',
      'ultimo_pago_op_uuid': 'op-vieja',
    });
    final servidor = jsonEncode({
      'id': 7,
      'nombre': 'Cliente Siete',
      'pagado_hasta': '2026-12-01',
      'ultimo_pago_op_uuid': 'op-nueva',
    });
    final fusion = await SyncEngine.instance.fusionarOptimistaF18ParaTest(
        'clientes',
        7,
        servidor,
        {
          7: {'editar_cliente'}
        });
    final m = jsonDecode(fusion) as Map<String, dynamic>;
    expect(m['pagado_hasta'], '2026-12-01');
    expect(m['ultimo_pago_op_uuid'], 'op-nueva');
  });

  test('GS-05: pago_mensual vivo SÍ conserva el pagado_hasta '
      'optimista local', () async {
    await _bdVacia();
    await _sembrarCliente(7, {
      'id': 7,
      'pagado_hasta': '2026-12-15',
      'ultimo_pago_op_uuid': 'op-propia',
    });
    final servidor = jsonEncode({
      'id': 7,
      'pagado_hasta': '2026-11-01',
      'ultimo_pago_op_uuid': 'op-vieja',
    });
    final fusion = await SyncEngine.instance.fusionarOptimistaF18ParaTest(
        'clientes',
        7,
        servidor,
        {
          7: {'pago_mensual'}
        });
    final m = jsonDecode(fusion) as Map<String, dynamic>;
    expect(m['pagado_hasta'], '2026-12-15');
    expect(m['ultimo_pago_op_uuid'], 'op-propia');
  });

  test('GS-05: en pagos, editar_pago vivo NO conserva el '
      'anulado local; anular_pago vivo SÍ', () async {
    await _bdVacia();
    await _sembrarPago(9, {'id': 9, 'monto': 2000, 'anulado': 1});
    final servidor =
        jsonEncode({'id': 9, 'monto': 2000, 'anulado': 0});

    final conEditar = await SyncEngine.instance
        .fusionarOptimistaF18ParaTest('pagos', 9, servidor, {
      9: {'editar_pago'}
    });
    expect((jsonDecode(conEditar) as Map)['anulado'], 0);

    final conAnular = await SyncEngine.instance
        .fusionarOptimistaF18ParaTest('pagos', 9, servidor, {
      9: {'anular_pago'}
    });
    expect((jsonDecode(conAnular) as Map)['anulado'], 1);
  });
}
