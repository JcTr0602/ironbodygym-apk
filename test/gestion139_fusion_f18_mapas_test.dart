/// Gestión 1.39 · G-B-06 — unidad de los mapas de ops
/// vivas por tipo (`clientesOpsVivasPorTipo` /
/// `pagosOpsVivasPorTipo`) que alimentan la fusión F-18
/// ampliada: agrupan los tipos de op viva por entidad,
/// excluyen las terminales y toleran el id en texto, con
/// el mismo criterio de los conjuntos de siempre
/// (`clientesConOpViva` / `pagosConOpViva`, que quedan
/// intactos para la exclusión F-19).
///
/// En la base 79ab3f4 estos métodos no existen: contra
/// ella el archivo no compila (esa es su reproducción).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _bdFresca() async {
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _marcarEstado(String uuid, String estado) async {
  final d = await LocalDb.instance.db;
  await d.update('ops_queue', {'estado': estado},
      where: 'op_uuid = ?', whereArgs: [uuid]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
  });

  test(
      'agrupa por entidad y por tipo; excluye '
      'terminales; tolera el id en texto', () async {
    await _bdFresca();
    final db = LocalDb.instance;
    await db.queueOp(
      opUuid: 'm-1',
      tipo: 'cambiar_estado',
      payload: {'cliente_id': 7, 'estado': 'inactivo'},
    );
    await db.queueOp(
      opUuid: 'm-2',
      tipo: 'cuenta_casa',
      payload: {'cliente_id': 7, 'activar': true},
    );
    // El id puede llegar en texto (parseo tolerante, el
    // mismo de los conjuntos de siempre).
    await db.queueOp(
      opUuid: 'm-3',
      tipo: 'editar_cliente',
      payload: {'cliente_id': '8', 'nombre': 'Ocho'},
    );
    // Terminal: no cuenta como viva.
    await db.queueOp(
      opUuid: 'm-4',
      tipo: 'cambiar_estado',
      payload: {'cliente_id': 9, 'estado': 'inactivo'},
    );
    await _marcarEstado('m-4', 'aplicada');
    await db.queueOp(
      opUuid: 'm-5',
      tipo: 'editar_pago',
      payload: {'pago_id': 55, 'monto': 2500},
    );
    await db.queueOp(
      opUuid: 'm-6',
      tipo: 'anular_pago',
      payload: {'pago_id': 55},
    );
    await db.queueOp(
      opUuid: 'm-7',
      tipo: 'editar_pago',
      payload: {'pago_id': 56, 'monto': 100},
    );
    await _marcarEstado('m-7', 'rechazada');

    expect(await db.clientesOpsVivasPorTipo(), {
      7: {'cambiar_estado', 'cuenta_casa'},
      8: {'editar_cliente'},
    });
    expect(await db.pagosOpsVivasPorTipo(), {
      55: {'editar_pago', 'anular_pago'},
    });
  });

  test(
      'sin ops, mapas vacíos; y los conjuntos de '
      'siempre conservan su contrato', () async {
    await _bdFresca();
    final db = LocalDb.instance;
    expect(await db.clientesOpsVivasPorTipo(), isEmpty);
    expect(await db.pagosOpsVivasPorTipo(), isEmpty);
    await db.queueOp(
      opUuid: 'm-8',
      tipo: 'pago_mensual',
      payload: {'cliente_id': 7, 'monto': 2000},
    );
    // F-19 sigue usando los conjuntos planos: intactos.
    expect(await db.clientesConOpViva(), {7});
    expect(await db.pagosConOpViva(), isEmpty);
    expect(await db.clientesOpsVivasPorTipo(), {
      7: {'pago_mensual'},
    });
  });
}
