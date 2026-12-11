/// 1.49 (A6d-24 · CRÍTICA confirmada): el intento de
/// Cuenta a la Casa vivía SOLO en la memoria de la
/// pantalla — si la app moría entre encolar la op y
/// encolar la foto, el reintento nacía con un uuid
/// nuevo y la Casa quedaba duplicada. La inscripción
/// normal persiste su intento en LocalDb desde la
/// 1.48 (P-GES-06); la Casa no lo hacía.
///
/// Contrato probado a nivel de LocalDb (la rama Casa de
/// inscribir.dart persiste/restaura/borra con estas
/// mismas llamadas, en los mismos puntos que la rama
/// normal): el intento Casa se guarda, se lee de
/// vuelta íntegro, vive en un hueco DISTINTO del
/// intento normal (ninguno pisa al otro) y se borra al
/// completar.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _abrirDbVacia() async {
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

void main() {
  group('A6d-24 · intento Casa persistido', () {
    test('guardar → leer devuelve el mismo intento; '
        'borrar lo cierra', () async {
      await _abrirDbVacia();
      expect(await LocalDb.instance.leerIntentoInscripcionCasa(),
          isNull);
      await LocalDb.instance.guardarIntentoInscripcionCasa(
        opUuid: 'uuid-casa-1',
        payloadJson: '{"nombre":"Casa Uno","cuenta_casa":1}',
        encolada: true,
      );
      final leido =
          await LocalDb.instance.leerIntentoInscripcionCasa();
      expect(leido, isNotNull);
      expect(leido!.opUuid, 'uuid-casa-1');
      expect(leido.payloadJson,
          '{"nombre":"Casa Uno","cuenta_casa":1}');
      expect(leido.encolada, isTrue);
      await LocalDb.instance.borrarIntentoInscripcionCasa();
      expect(await LocalDb.instance.leerIntentoInscripcionCasa(),
          isNull);
    });

    test('el hueco Casa y el hueco normal son '
        'independientes: ninguno pisa al otro', () async {
      await _abrirDbVacia();
      await LocalDb.instance.guardarIntentoInscripcion(
        opUuid: 'uuid-normal-1',
        payloadJson: '{"nombre":"Normal Uno"}',
        encolada: false,
      );
      await LocalDb.instance.guardarIntentoInscripcionCasa(
        opUuid: 'uuid-casa-1',
        payloadJson: '{"nombre":"Casa Uno","cuenta_casa":1}',
        encolada: true,
      );
      final normal =
          await LocalDb.instance.leerIntentoInscripcion();
      final casa =
          await LocalDb.instance.leerIntentoInscripcionCasa();
      expect(normal!.opUuid, 'uuid-normal-1');
      expect(normal.encolada, isFalse);
      expect(casa!.opUuid, 'uuid-casa-1');
      expect(casa.encolada, isTrue);
      // Borrar la Casa no toca el intento normal.
      await LocalDb.instance.borrarIntentoInscripcionCasa();
      expect(await LocalDb.instance.leerIntentoInscripcionCasa(),
          isNull);
      expect(
          (await LocalDb.instance.leerIntentoInscripcion())!
              .opUuid,
          'uuid-normal-1');
    });
  });
}
