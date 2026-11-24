// ARGÓN M2-04 (MATIZ: núcleo confirmado) — tras encolar
// anular_pago/editar_pago, el pago cambiaba en el espejo
// al instante pero clientes.pagado_hasta quedaba FANTASMA
// hasta el pull: la ficha seguía «AL DÍA» por el pago
// anulado y un cobro inmediato apilaba sobre él.
//
// Cazador: la cadena local replaya la canónica del
// servidor (orden fecha/id, base max(cobertura, fecha) o
// la explícita, días por período, sin semilla de
// inscripción, anulados fuera) y recomputarPagadoHastaLocal
// deja el espejo del cliente con el vencimiento real.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> _pago(int id, String fecha,
        {String periodo = 'mensual',
        int meses = 1,
        int? dias,
        String? base,
        bool anulado = false}) =>
    {
      'id': id,
      'cliente_id': 62,
      'fecha': fecha,
      'monto': 2000,
      'metodo': 'efectivo',
      'periodo': periodo,
      'meses': meses,
      if (dias != null) 'dias': dias,
      if (base != null) 'base': base,
      if (anulado) 'anulado': 1,
    };

void main() {
  group('M2-04 · cadenaPagadoHastaLocal (pura)', () {
    test('apila desde los pagos: el segundo monta sobre '
        'la cobertura del primero', () {
      final hasta = cadenaPagadoHastaLocal([
        _pago(1, '2026-10-01'),
        _pago(2, '2026-10-20'),
      ]);
      // 1º: 10-01 + 30 = 10-31 · 2º: base max(10-31, 10-20)
      // = 10-31 + 30 = 11-30.
      expect(hasta, '2026-11-30');
    });

    test('el anulado no cuenta: la cadena cae al pago vivo',
        () {
      final hasta = cadenaPagadoHastaLocal([
        _pago(1, '2026-10-01'),
        _pago(2, '2026-10-20', anulado: true),
      ]);
      expect(hasta, '2026-10-31');
    });

    test('sin pagos vivos no hay vencimiento', () {
      expect(cadenaPagadoHastaLocal([]), isNull);
      expect(
          cadenaPagadoHastaLocal(
              [_pago(1, '2026-10-01', anulado: true)]),
          isNull);
    });

    test('el orden es (fecha, id), no el de llegada', () {
      final hasta = cadenaPagadoHastaLocal([
        _pago(2, '2026-10-20'),
        _pago(1, '2026-10-01'),
      ]);
      expect(hasta, '2026-11-30');
    });

    test('la base explícita de la fila manda', () {
      final hasta = cadenaPagadoHastaLocal([
        _pago(1, '2026-10-01', base: '2026-12-01'),
      ]);
      expect(hasta, '2026-12-31');
    });

    test('los días salen del período, como el servidor', () {
      expect(
          cadenaPagadoHastaLocal(
              [_pago(1, '2026-10-01', periodo: 'semanal')]),
          '2026-10-08');
      expect(
          cadenaPagadoHastaLocal(
              [_pago(1, '2026-10-01', periodo: 'quincenal')]),
          '2026-10-16');
      expect(
          cadenaPagadoHastaLocal(
              [_pago(1, '2026-10-01', periodo: 'diario')]),
          '2026-10-02');
      expect(
          cadenaPagadoHastaLocal([
            _pago(1, '2026-10-01', periodo: 'personalizado', dias: 10)
          ]),
          '2026-10-11');
      expect(
          cadenaPagadoHastaLocal(
              [_pago(1, '2026-10-01', meses: 2)]),
          '2026-11-30');
    });
  });

  group('M2-04 · recomputarPagadoHastaLocal (espejo)', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = 'test_argon_m2_04.db';
      try {
        await Supabase.initialize(
            url: 'http://127.0.0.1:9', anonKey: 'dummy');
      } catch (_) {}
    });

    setUp(() async {
      final dir = await getDatabasesPath();
      for (final suf in ['', '-wal', '-shm']) {
        try {
          await File(p.join(dir, 'test_argon_m2_04.db$suf')).delete();
        } catch (_) {}
      }
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
    });

    Future<void> sembrar({required bool segundoAnulado}) async {
      await LocalDb.instance.upsertMirror('clientes', 62, {
        'id': 62,
        'nombre': 'Fantasma M2',
        'estado': 'activo',
        // El fantasma: tras anular el 2º pago, el espejo
        // seguía diciendo 11-30 hasta el pull.
        'pagado_hasta': '2026-11-30',
      }, 1);
      await LocalDb.instance.upsertMirror(
          'pagos', 1, _pago(1, '2026-10-01'), 1);
      await LocalDb.instance.upsertMirror('pagos', 2,
          _pago(2, '2026-10-20', anulado: segundoAnulado), 2);
    }

    test('con el 2º pago anulado en el espejo, el '
        'vencimiento baja al del pago vivo', () async {
      await sembrar(segundoAnulado: true);
      final hasta = await recomputarPagadoHastaLocal(62);
      expect(hasta, '2026-10-31');
      final c = await clientePorId(62);
      expect(c?['pagado_hasta'], '2026-10-31',
          reason: 'la ficha ya no anuncia el pago anulado');
    });

    test('sin anulación, el recomputo confirma el apilado',
        () async {
      await sembrar(segundoAnulado: false);
      final hasta = await recomputarPagadoHastaLocal(62);
      expect(hasta, '2026-11-30');
      final c = await clientePorId(62);
      expect(c?['pagado_hasta'], '2026-11-30');
    });
  });
}
