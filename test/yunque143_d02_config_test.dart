/// YUNQUE 1.42 → 1.43 · D-02: `LocalDb.setConfigNegocio`
/// escribía SIEMPRE `sync_estado='pending'` y `version=1`,
/// también en el write-through que alinea la config con el
/// valor que el SERVIDOR acaba de dar: la fila quedaba
/// mintiendo (un futuro push por 'pending' republicaría el
/// eco del servidor, y la versión no contaba nada).
///
/// Verificado por grep antes de corregir: ningún lector
/// consume el `sync_estado` de config_negocio salvo la
/// guarda Y-3 (`getConfigNegocioFila`, que exige autoría
/// 'dueno' exacta), y nadie lee `version`.
///
/// Regla corregida: 'pending' SOLO para la edición local
/// del dueño (la que encola op y aún no viajó); cualquier
/// escritura de origen servidor ('sync') deja la fila
/// 'synced'. La versión ya no se reinicia a 1: nace en 1,
/// se conserva si el valor no cambia y sube 1 por cambio.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  try {
    await File(p.join(dir, 'ironbody.db')).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<({String estado, int version})> _fila(String clave) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('config_negocio',
      columns: ['sync_estado', 'version'],
      where: 'clave = ?',
      whereArgs: [clave],
      limit: 1);
  return (
    estado: rows.first['sync_estado'] as String,
    version: (rows.first['version'] as num).toInt(),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('D-02 · setConfigNegocio no miente', () {
    setUp(() async {
      await _bdVacia();
    });

    test('una escritura de origen servidor nace synced, no pending',
        () async {
      await LocalDb.instance.setConfigNegocio('clave_x', '100', 'sync');
      final f = await _fila('clave_x');
      expect(f.estado, 'synced',
          reason: 'el valor viene DEL servidor: no hay nada '
              'pendiente de viajar');
      expect(f.version, 1);
    });

    test('la versión no se reinicia a 1: sube por cambio y se '
        'conserva sin cambio', () async {
      await LocalDb.instance.setConfigNegocio('clave_x', '100', 'sync');
      await LocalDb.instance.setConfigNegocio('clave_x', '100', 'sync');
      var f = await _fila('clave_x');
      expect(f.version, 1,
          reason: 'reescribir el mismo valor no es un cambio');
      await LocalDb.instance.setConfigNegocio('clave_x', '200', 'sync');
      f = await _fila('clave_x');
      expect(f.version, 2,
          reason: 'un cambio de valor sube la versión, no la '
              'reinicia a 1');
      expect(f.estado, 'synced');
    });

    test('la edición local del dueño SÍ queda pending (la guarda '
        'Y-3 depende de ello)', () async {
      await LocalDb.instance.setConfigNegocio('clave_x', '100', 'sync');
      await LocalDb.instance
          .setConfigNegocio('clave_x', '300', 'dueno');
      final f = await _fila('clave_x');
      expect(f.estado, 'pending',
          reason: 'la edición del dueño encola op: hasta que '
              'viaje, la fila está pendiente de verdad');
      expect(f.version, 2);
    });

    test('el write-through de getPagoEntrenador deja la fila '
        'synced (antes quedaba pending para siempre)', () async {
      await LocalDb.instance
          .setAjustes({'pago_entrenador_por_cliente': 250.0});
      final pago = await PerfilService.instance.getPagoEntrenador();
      expect(pago, 250);
      final f = await _fila('pago_entrenador_por_cliente');
      expect(f.estado, 'synced',
          reason: 'la alineación con el servidor no es una '
              'edición local pendiente');
    });
  });
}
