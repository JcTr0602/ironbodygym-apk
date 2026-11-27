/// ACT-IMPL-4 y ACT-IMPL-8 (frente Actividad):
///
/// - 4 (H6.1): actividadPosteriorALectura juzga el ts del
///   feed como hora de PARED habanera: lo de 10 minutos
///   después de la visita cuenta (antes se reconstruía como
///   UTC y el badge despertaba 5 horas tarde).
/// - 8 (H5.5): montoCobradoUsdOp valora el saldo de un fiado
///   en USD desde su payload (monto/moneda de la 1.15 V2).
/// - 8 (H5.6): montoCobradoCupOp en la rama compuesta
///   (inscripción + venta) pasa la marca de Cuenta a la
///   Casa: la mensualidad no cobrada vale 0 y la venta sí.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/ui/actividad.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> _op(String tipo, Map<String, dynamic> payload) =>
    {'tipo': tipo, 'payload': jsonEncode(payload)};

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
  group('ACT-IMPL-4 · actividadPosteriorALectura', () {
    // Marca de lectura: 2026-11-26 14:00 hora de La Habana,
    // guardada como la guarda _marcarLeidas (isoHabana).
    const vista = '2026-11-26T14:00:00-05:00';

    test('un ítem 10 min posterior a la visita SÍ cuenta', () {
      expect(
          actividadPosteriorALectura('2026-11-26 14:10:00', vista),
          isTrue);
    });

    test('un ítem anterior a la visita no cuenta', () {
      expect(
          actividadPosteriorALectura('2026-11-26 13:50:00', vista),
          isFalse);
    });

    test('el escenario del defecto: a las 18:30 habaneras el '
        'ítem de las 14:10 ya contaba (no 5 h después)', () {
      // Con la lectura vieja (ts reconstruido como UTC), el
      // ítem de las 14:10 «UTC» solo superaba la marca de las
      // 19:00 UTC (= 14:00 Habana) a las 19:10 UTC.
      expect(
          actividadPosteriorALectura('2026-11-26 14:10:00', vista),
          isTrue);
      expect(
          actividadPosteriorALectura('2026-11-26 09:00:00', vista),
          isFalse);
    });

    test('sin marca: todo cuenta (primera vez)', () {
      expect(actividadPosteriorALectura('2026-11-26 00:01:00', ''),
          isTrue);
    });
  });

  group('ACT-IMPL-8 · montoCobradoUsdOp con saldos', () {
    test('saldo de fiado en USD: vale su monto del payload', () {
      final op = _op('saldar_fiado_suplemento', {
        'venta_id': 42,
        'fecha': '2026-11-26',
        'metodo': 'efectivo',
        'monto': 30.0,
        'moneda': 'USD',
      });
      expect(montoCobradoUsdOp(op), 30.0);
    });

    test('saldo en CUP: 0 en la vía USD', () {
      final op = _op('saldar_fiado_suplemento', {
        'venta_id': 42,
        'fecha': '2026-11-26',
        'metodo': 'efectivo',
        'monto': 900.0,
        'moneda': 'CUP',
      });
      expect(montoCobradoUsdOp(op), 0);
    });

    test('saldo USD sin monto (op vieja): 0, sin inventar', () {
      final op = _op('saldar_fiado_suplemento', {
        'venta_id': 42,
        'moneda': 'USD',
      });
      expect(montoCobradoUsdOp(op), 0);
    });
  });

  group('ACT-IMPL-8 · montoCobradoCupOp e inscripción Casa '
      'compuesta', () {
    test('Casa + venta: la mensualidad vale 0, la venta suma',
        () async {
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(
        url: 'http://127.0.0.1:9',
        anonKey: 'dummy',
      );
      await _abrirDbVacia();
      final opCasa = _op('inscripcion_venta_suplemento', {
        'metodo_pago': 'efectivo',
        'cliente': {
          'nombre': 'Familiar Casa',
          'cuenta_casa': 1,
        },
        'venta': {'cantidad': 2, 'precio': 100.0, 'moneda': 'CUP'},
      });
      expect(await montoCobradoCupOp(opCasa), 200);

      // Control: sin la marca Casa, la misma op suma la
      // mensualidad estándar (2000) + la venta (200).
      final opNormal = _op('inscripcion_venta_suplemento', {
        'metodo_pago': 'efectivo',
        'cliente': {'nombre': 'Cliente Normal'},
        'venta': {'cantidad': 2, 'precio': 100.0, 'moneda': 'CUP'},
      });
      expect(await montoCobradoCupOp(opNormal), 2200);
    });
  });
}
