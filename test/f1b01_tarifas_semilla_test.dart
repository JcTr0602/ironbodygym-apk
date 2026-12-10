/// F1B-01 (Gestión 1.48, ALTA): las semillas de tarifa especial
/// resucitan tarifas retiradas.
///
/// Hasta 1.47, toda instalación limpia (y la migración oldV<41)
/// sembraba seed_esp_145 (Yennifer, transferencia 2000) y
/// seed_esp_70 (Kevin, efectivo 1000) con actualizada_ts = hora
/// de instalación, y fusionarTarifasEspeciales dejaba ganar a la
/// fila local más reciente: las tarifas especiales de ambos se
/// retiraron el 2026-12-01, pero un teléfono nuevo las cobraba
/// igual (2000/1000 en vez de 5000/4000).
///
/// Corrección verificada aquí:
/// 1. Instalación limpia SIN semillas (la tabla nace vacía).
/// 2. Toda fila sembrada queda subordinada al espejo: el espejo
///    sin la tarifa gana sobre cualquier resto local sembrado.
/// 3. Una tarifa especial VIGENTE en el espejo sobrevive a la
///    fusión (la subordinación no borra lo que el servidor sí
///    tiene).
/// 4. Las filas NO sembradas conservan la regla de siempre (el
///    cambio local más reciente no lo pisa el espejo viejo).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tarifa_especial.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return await LocalDb.instance.db;
}

/// Resto sembrado tal como nacía hasta 1.47: activa, con el
/// sello de la hora de instalación (posterior a la revocación
/// del 2026-12-01 en el servidor).
Map<String, dynamic> _semillaYennifer() => {
      'id': kSeedTarifaYennifer,
      'cliente_id': 145,
      'nombre': 'Yennifer transfer 2000',
      'monto_efectivo': null,
      'monto_transferencia': 2000.0,
      'periodo': 'mensual',
      'vigente_desde': '2026-10-24',
      'vigente_hasta': null,
      'motivo': 'pactada',
      'activa': 1,
      'historial': '[]',
      'creada_ts': '2026-12-10T10:00:00-04:00',
      'actualizada_ts': '2026-12-10T10:00:00-04:00',
    };

Map<String, dynamic> _semillaKevin() => {
      'id': kSeedTarifaKevin,
      'cliente_id': 70,
      'nombre': 'Kevin 1000',
      'monto_efectivo': 1000.0,
      'monto_transferencia': null,
      'periodo': 'mensual',
      'vigente_desde': '2026-10-24',
      'vigente_hasta': null,
      'motivo': 'pactada',
      'activa': 1,
      'historial': '[]',
      'creada_ts': '2026-12-10T10:00:00-04:00',
      'actualizada_ts': '2026-12-10T10:00:00-04:00',
    };

/// Fila de espejo (forma cruda del pull: historial como lista).
Map<String, dynamic> _espejo({
  required String id,
  required int clienteId,
  double? efectivo,
  double? transferencia,
  int activa = 1,
  String ts = '2026-11-01T09:00:00-04:00',
}) =>
    {
      'id': id,
      'cliente_id': clienteId,
      'nombre': 'Del servidor',
      'monto_efectivo': efectivo,
      'monto_transferencia': transferencia,
      'periodo': 'mensual',
      'vigente_desde': '2026-11-01',
      'vigente_hasta': null,
      'motivo': 'otorgada',
      'activa': activa,
      'historial': <dynamic>[],
      'creada_ts': ts,
      'actualizada_ts': ts,
    };

void main() {
  group('F1B-01 · instalación limpia', () {
    test('sin semillas: tarifa_especial nace vacía', () async {
      final db = await _abrirDbVacia();
      expect(await db.query('tarifa_especial'), isEmpty);
    });
  });

  group('F1B-01 · subordinación de la sembrada al espejo', () {
    test('espejo sin la tarifa gana sobre el resto sembrado', () {
      // El espejo bajó (trae la tarifa de OTRO cliente) y no
      // trae nada de 145 ni de 70: en el servidor esas tarifas
      // no existen (retiradas el 2026-12-01).
      final out = fusionarTarifasEspeciales(
        [_semillaYennifer(), _semillaKevin()],
        [_espejo(id: 'srv-1', clienteId: 999, transferencia: 1500)],
      );
      expect(out.where((f) => esIdSemillaTarifa('${f['id']}')),
          isEmpty);
      expect(out.map((f) => f['cliente_id']), isNot(contains(145)));
      expect(out.map((f) => f['cliente_id']), isNot(contains(70)));
    });

    test('espejo con el mismo id inactivo gana aunque sea más viejo',
        () {
      final out = fusionarTarifasEspeciales(
        [_semillaYennifer()],
        [
          _espejo(
              id: kSeedTarifaYennifer,
              clienteId: 145,
              transferencia: 2000,
              activa: 0,
              ts: '2026-12-01T08:00:00-04:00'),
        ],
      );
      expect(out, hasLength(1));
      expect(out.first['activa'], 0,
          reason: 'la revocación del servidor manda sobre la '
              'semilla recién nacida');
    });

    test('tarifa VIGENTE del espejo para el mismo cliente sobrevive '
        'y la sembrada sale', () {
      // El servidor SÍ tiene una tarifa vigente para Yennifer
      // (otro id, otros montos): no se borra; la sembrada, fuera.
      final out = fusionarTarifasEspeciales(
        [_semillaYennifer()],
        [
          _espejo(
              id: 'srv-yen-2',
              clienteId: 145,
              transferencia: 3000,
              ts: '2026-12-05T09:00:00-04:00'),
        ],
      );
      expect(out, hasLength(1));
      expect(out.first['id'], 'srv-yen-2');
      expect(out.first['activa'], 1);
      expect(out.first['monto_transferencia'], 3000.0);
    });

    test('tarifa vigente del espejo con el id de la semilla '
        'sobrevive con los valores del espejo', () {
      final out = fusionarTarifasEspeciales(
        [_semillaKevin()],
        [
          _espejo(
              id: kSeedTarifaKevin,
              clienteId: 70,
              efectivo: 1800,
              ts: '2026-11-15T09:00:00-04:00'),
        ],
      );
      expect(out, hasLength(1));
      expect(out.first['activa'], 1);
      expect(out.first['monto_efectivo'], 1800.0,
          reason: 'manda el espejo, no el 1000 de la semilla');
    });

    test('sin pull todavía (espejo vacío) la sembrada se conserva: '
        'aún no hay evidencia del servidor', () {
      final out = fusionarTarifasEspeciales(
          [_semillaYennifer(), _semillaKevin()], const []);
      expect(out, hasLength(2));
    });

    test('fila NO sembrada más reciente sigue ganando al espejo '
        'viejo (regla de siempre intacta)', () {
      final out = fusionarTarifasEspeciales(
        [
          {
            'id': 'uuid-local',
            'cliente_id': 555,
            'periodo': 'mensual',
            'activa': 0,
            'actualizada_ts': '2026-12-09T12:00:00-04:00',
          },
        ],
        [
          _espejo(
              id: 'uuid-local',
              clienteId: 555,
              efectivo: 900,
              ts: '2026-12-01T09:00:00-04:00'),
        ],
      );
      expect(out, hasLength(1));
      expect(out.first['activa'], 0,
          reason: 'la revocación offline local no la pisa el '
              'espejo viejo');
    });
  });
}
