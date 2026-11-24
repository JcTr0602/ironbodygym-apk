/// Argón M4A-03 (adjudicado): las mutaciones de cliente
/// cuenta_casa, set_cliente_protegido, eliminar_cliente y
/// regalar_dias_premio faltaban en
/// `_tiposMutacionClienteExistente`: su rechazo no encendía
/// NINGÚN remedio y la pintura optimista quedaba divergente
/// para siempre (el manifiesto devuelve h=NULL para
/// sync_clientes y el pull protegido es un delta: una fila
/// cuyo seq no avanzó nunca vuelve). Ahora encienden el
/// pull protegido Y la re-descarga forzada de clientes.
///
/// Se ejerce por la costura `bumpConReversionParaTest`
/// (muerte local en revisión, el mismo desenlace que un
/// rechazo para el espejo) y se observan la bandera
/// `pullProtegidoPendienteParaTest` y la meta
/// `forzar_redescarga_clientes`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  LocalDb.nombreArchivoDbForzado = 'test_m4a03.db';
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_m4a03.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  return await LocalDb.instance.db;
}

Future<void> _sembrarOp(
  Database db, {
  required String uuid,
  required String tipo,
  Map<String, dynamic> payload = const {},
}) async {
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': tipo,
    'payload': jsonEncode(payload),
    'estado': 'enviada',
    'creada_ts': '2026-11-11T10:00:00-04:00',
  });
}

Future<String?> _estadoOp(Database db, String uuid) async {
  final filas = await db.query('ops_queue',
      columns: ['estado'], where: 'op_uuid=?', whereArgs: [uuid]);
  return filas.single['estado'] as String?;
}

Future<void> _bump(Database db, String tipo) async {
  await _sembrarOp(db,
      uuid: 'op-m4a03-$tipo',
      tipo: tipo,
      payload: {'cliente_id': 42});
  await SyncEngine.instance.bumpConReversionParaTest(
    {
      'op_uuid': 'op-m4a03-$tipo',
      'tipo': tipo,
      'payload': jsonEncode({'cliente_id': 42}),
    },
    'HTTP 422',
    httpStatus: 422,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('M4A-03 · mutaciones de cliente sin remedio', () {
    late Database db;

    setUp(() async {
      db = await _abrirDbVacia();
      SyncEngine.instance.limpiarPullProtegidoParaTest();
    });

    for (final tipo in [
      'cuenta_casa',
      'set_cliente_protegido',
      'eliminar_cliente',
      'regalar_dias_premio',
    ]) {
      test('la muerte en revisión de $tipo enciende el pull '
          'protegido y la re-descarga forzada de clientes',
          () async {
        await _bump(db, tipo);
        expect(await _estadoOp(db, 'op-m4a03-$tipo'),
            'necesita_revision');
        expect(SyncEngine.instance.pullProtegidoPendienteParaTest,
            isTrue,
            reason: '$tipo muta un cliente existente: su '
                'rechazo pide el pull protegido AT-04');
        expect(await LocalDb.instance.getMeta(
                'forzar_redescarga_clientes'),
            '1',
            reason: 'sin la re-descarga forzada, la fila '
                'divergente de $tipo es invisible para el '
                'delta y para el manifiesto (h=NULL): la '
                'divergencia sería permanente');
      });
    }

    test('control · editar_cliente (conjunto previo) pide el '
        'pull protegido pero NO la re-descarga forzada',
        () async {
      await _bump(db, 'editar_cliente');
      expect(SyncEngine.instance.pullProtegidoPendienteParaTest,
          isTrue);
      expect(
          await LocalDb.instance
              .getMeta('forzar_redescarga_clientes'),
          isNot('1'),
          reason: 'el remedio de los tipos previos no cambia '
              '(M4A-03 solo añade el subconjunto nuevo)');
    });

    test('control · editar_pago (pagos) no enciende remedios '
        'de clientes', () async {
      await _bump(db, 'editar_pago');
      expect(SyncEngine.instance.pullProtegidoPendienteParaTest,
          isFalse,
          reason: 'la divergencia de pagos la cura el '
              'manifiesto completo (hash de contenido): no '
              'entra en el conjunto de clientes');
      expect(
          await LocalDb.instance
              .getMeta('forzar_redescarga_clientes'),
          isNot('1'));
    });
  });
}
