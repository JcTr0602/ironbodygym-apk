/// 1.37 (ASYNC-01, SYNC-02 adjudicado) — `_forzarAtascadas`
/// verifica contra el servidor ANTES de degradar
/// 'enviada' → 'pendiente'.
///
/// El defecto: la degradación a ciegas devolvía a
/// 'pendiente' — y por tanto a CANCELABLE — una op que el
/// servidor ya había aplicado; al cancelarla, el teléfono
/// deshacía el efecto local y el servidor conservaba el
/// cobro. Aquí se fija:
/// - la decisión pura (uuidsADegradarTrasVerificacion);
/// - el comportamiento con BD: aplicada en el servidor →
///   queda aplicada y jamás cancelable; desconocida →
///   se degrada; en vuelo → sigue 'enviada'; verificación
///   fallida → no se degrada ninguna.
/// La verificación se inyecta por la costura (sin red).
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
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'ironbody.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

String _vieja() => DateTime.now()
    .subtract(const Duration(minutes: 10))
    .toIso8601String();

Future<void> _insertarEnviadaVieja(String uuid) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': jsonEncode({'cliente_id': 7}),
    'estado': 'enviada',
    'enviada_ts': _vieja(),
    'creada_ts': _vieja(),
  });
}

Future<String?> _estadoDe(String uuid) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('ops_queue',
      columns: ['estado'], where: 'op_uuid = ?', whereArgs: [uuid]);
  return rows.isEmpty ? null : rows.first['estado'] as String?;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('decisión pura uuidsADegradarTrasVerificacion', () {
    test('sin verificación no se degrada ninguna', () {
      expect(
          uuidsADegradarTrasVerificacion(
            candidatas: const ['a', 'b'],
            verificada: false,
            resueltasPorServidor: const {},
            enVuelo: const {},
          ),
          isEmpty);
    });

    test('la resuelta por el servidor jamás se degrada', () {
      expect(
          uuidsADegradarTrasVerificacion(
            candidatas: const ['a', 'b'],
            verificada: true,
            resueltasPorServidor: const {'a'},
            enVuelo: const {},
          ),
          ['b']);
    });

    test('la que el servidor conoce en vuelo no se degrada', () {
      expect(
          uuidsADegradarTrasVerificacion(
            candidatas: const ['a', 'b'],
            verificada: true,
            resueltasPorServidor: const {},
            enVuelo: const {'a'},
          ),
          ['b']);
    });

    test('solo se degrada la que el servidor no conoce', () {
      expect(
          uuidsADegradarTrasVerificacion(
            candidatas: const ['a'],
            verificada: true,
            resueltasPorServidor: const {},
            enVuelo: const {},
          ),
          ['a']);
    });
  });

  group('con BD (costura de verificación inyectada)', () {
    test('aplicada en el servidor: queda aplicada y no es cancelable',
        () async {
      await _bdVacia();
      await _insertarEnviadaVieja('op-aplicada');
      final n = await SyncEngine.instance.reactivarAtascadasVerificadas(
        verificar: (uuids) async => {
          'op-aplicada': (
            estado: 'aplicada',
            resultado: {'ok': true},
            error: null,
          ),
        },
      );
      expect(n, 0, reason: 'no se degradó ninguna');
      expect(await _estadoDe('op-aplicada'), 'aplicada');
      expect(await LocalDb.instance.cancelOp('op-aplicada'), isFalse,
          reason: 'una aplicada jamás vuelve a ser cancelable');
    });

    test('desconocida por el servidor: se degrada a pendiente', () async {
      await _bdVacia();
      await _insertarEnviadaVieja('op-perdida');
      final n = await SyncEngine.instance.reactivarAtascadasVerificadas(
        verificar: (uuids) async => {},
      );
      expect(n, 1);
      expect(await _estadoDe('op-perdida'), 'pendiente');
    });

    test('en vuelo en el servidor: sigue enviada, no se degrada',
        () async {
      await _bdVacia();
      await _insertarEnviadaVieja('op-envuelo');
      final n = await SyncEngine.instance.reactivarAtascadasVerificadas(
        verificar: (uuids) async => {
          'op-envuelo': (
            estado: 'pendiente',
            resultado: null,
            error: null,
          ),
        },
      );
      expect(n, 0);
      expect(await _estadoDe('op-envuelo'), 'enviada');
    });

    test('la verificación falla (red): no se degrada ninguna', () async {
      await _bdVacia();
      await _insertarEnviadaVieja('op-sinred');
      final n = await SyncEngine.instance.reactivarAtascadasVerificadas(
        verificar: (uuids) async => throw Exception('sin red'),
      );
      expect(n, 0);
      expect(await _estadoDe('op-sinred'), 'enviada');
    });
  });
}
