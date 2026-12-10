/// P-GES-06 (1.48): registro verificado.
///
/// - parseMonedaMiles: «3.000» son tres mil (miles de la
///   casa), «3,50» son 3.5 y «3.5» sigue siendo decimal.
/// - guardarRutinaVerificado: si la RPC de guardado falla
///   pero la rutina SÍ aterrizó (timeout), el resultado es
///   guardada; si no aterrizó, noGuardada; si ni la
///   comprobación responde, sinConfirmar.
/// - El intento de inscripción se persiste en LocalDb antes
///   de encolar y la corrección tras encolar actualiza el
///   payload de la op pendiente con el MISMO uuid (B06-P5).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/editor_rutinas_gym.dart';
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
  group('parseMonedaMiles', () {
    test('los grupos de tres tras el punto son miles', () {
      expect(parseMonedaMiles('3.000'), 3000);
      expect(parseMonedaMiles('12.500'), 12500);
      expect(parseMonedaMiles('1.234.567'), 1234567);
    });

    test('la coma y el punto sin grupos siguen decimales', () {
      expect(parseMonedaMiles('3,50'), 3.5);
      expect(parseMonedaMiles('3.5'), 3.5);
      expect(parseMonedaMiles('3000.75'), 3000.75);
      expect(parseMonedaMiles('450'), 450);
    });

    test('lo no numérico es null', () {
      expect(parseMonedaMiles('abc'), isNull);
      expect(parseMonedaMiles(''), isNull);
    });
  });

  group('guardarRutinaVerificado', () {
    final guardada = RutinaGymAdmin(
        id: 7, nombre: 'Pierna', fichaIds: const ['f1', 'f2']);

    test('timeout pero la rutina aterrizó: guardada', () async {
      final r = await guardarRutinaVerificado(
        guardar: () async => throw Exception('timeout'),
        listar: () async => [guardada],
        idEditado: 7,
        nombre: 'Pierna',
        fichaIds: const ['f1', 'f2'],
      );
      expect(r, ResultadoGuardadoRutina.guardada);
    });

    test('fallo y la lista no la refleja: noGuardada', () async {
      final r = await guardarRutinaVerificado(
        guardar: () async => throw Exception('sin red'),
        listar: () async => const [],
        idEditado: 7,
        nombre: 'Pierna',
        fichaIds: const ['f1', 'f2'],
      );
      expect(r, ResultadoGuardadoRutina.noGuardada);
    });

    test('ni la comprobación responde: sinConfirmar', () async {
      final r = await guardarRutinaVerificado(
        guardar: () async => throw Exception('timeout'),
        listar: () async => throw Exception('timeout'),
        idEditado: null,
        nombre: 'Pierna',
        fichaIds: const ['f1'],
      );
      expect(r, ResultadoGuardadoRutina.sinConfirmar);
    });

    test('creación reflejada por nombre y fichas', () async {
      final r = await guardarRutinaVerificado(
        guardar: () async => throw Exception('timeout'),
        listar: () async => [guardada],
        idEditado: null,
        nombre: 'Pierna',
        fichaIds: const ['f2', 'f1'],
      );
      expect(r, ResultadoGuardadoRutina.guardada);
    });
  });

  group('intento de inscripción persistido (B06-P5)', () {
    test('guardar/leer/borrar el intento en LocalDb', () async {
      await _abrirDbVacia();
      await LocalDb.instance.guardarIntentoInscripcion(
        opUuid: 'uuid-intento-1',
        payloadJson: '{"nombre":"Ana"}',
        encolada: false,
      );
      final leido = await LocalDb.instance.leerIntentoInscripcion();
      expect(leido, isNotNull);
      expect(leido!.opUuid, 'uuid-intento-1');
      expect(leido.payloadJson, '{"nombre":"Ana"}');
      expect(leido.encolada, isFalse);
      await LocalDb.instance.borrarIntentoInscripcion();
      expect(await LocalDb.instance.leerIntentoInscripcion(),
          isNull);
    });

    test('la corrección tras encolar actualiza el payload de '
        'la op pendiente con el mismo uuid', () async {
      await _abrirDbVacia();
      await LocalDb.instance.queueOp(
        opUuid: 'uuid-intento-2',
        tipo: 'inscribir',
        payload: {'nombre': 'Ana', 'telefono': '11111111'},
      );
      final ok = await LocalDb.instance.actualizarPayloadOpPendiente(
        'uuid-intento-2',
        {'nombre': 'Ana', 'telefono': '22222222'},
      );
      expect(ok, isTrue);
      final ops = await LocalDb.instance.pendingOps();
      final inscribir = ops.where((o) => o['tipo'] == 'inscribir');
      // Una sola op de alta, con los datos corregidos.
      expect(inscribir, hasLength(1));
      final payload =
          jsonDecode('${inscribir.single['payload']}') as Map;
      expect(payload['telefono'], '22222222');
    });
  });
}
