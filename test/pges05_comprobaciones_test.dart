/// P-GES-05 (1.48): las comprobaciones nunca colapsan
/// «no se pudo comprobar» con «no hay».
///
/// - buscarOpRecienteParecida distingue parecida / sin
///   parecida / no verificable (payload ilegible).
/// - El resumen de coincidencia enseña qué coincide.
/// - encolarSaldarFiado es fail-closed ante un payload de
///   saldo ilegible en la cola: no encola otro cobro.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/cuentas_por_cobrar.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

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

Future<void> _insertarOpCruda(String tipo, String payload) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': const Uuid().v4(),
    'tipo': tipo,
    'payload': payload,
    'estado': 'pendiente',
    'creada_ts': isoHabana(ahoraHabana()),
  });
}

void main() {
  group('buscarOpRecienteParecida', () {
    test('sin ops: sinParecida (comprobado, no «no verificable»)',
        () async {
      await _abrirDbVacia();
      final r = await buscarOpRecienteParecida(
          tipo: 'venta_suplemento', coincide: (_) => true);
      expect(r.estado, EstadoParecida.sinParecida);
    });

    test('con una op que coincide: parecida con su payload',
        () async {
      await _abrirDbVacia();
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'venta_suplemento',
        payload: {'suplemento_id': 7, 'cantidad': 2, 'precio': 30.0},
      );
      final r = await buscarOpRecienteParecida(
        tipo: 'venta_suplemento',
        coincide: (p) => p['suplemento_id'] == 7,
      );
      expect(r.estado, EstadoParecida.parecida);
      expect(r.payload?['cantidad'], 2);
    });

    test('payload ilegible reciente: noVerificable, nunca '
        'sinParecida', () async {
      await _abrirDbVacia();
      await _insertarOpCruda('venta_suplemento', '{esto no es json');
      final r = await buscarOpRecienteParecida(
          tipo: 'venta_suplemento', coincide: (_) => false);
      expect(r.estado, EstadoParecida.noVerificable);
      expect(r.motivoNoVerificable, 'payload_ilegible');
    });

    test('opRecienteParecida (envoltorio) sigue devolviendo '
        'la op o null', () async {
      await _abrirDbVacia();
      expect(
          await opRecienteParecida(
              tipo: 'venta_suplemento', coincide: (_) => true),
          isNull);
    });
  });

  test('resumenCoincidenciaParecida nombra los campos que '
      'coinciden', () {
    final txt = resumenCoincidenciaParecida({
      'cliente_id': 232,
      'monto': 6000,
      'metodo_pago': 'efectivo',
      'periodo': 'mensual',
    });
    expect(txt, contains('cliente: 232'));
    expect(txt, contains('monto: 6000'));
    expect(txt, contains('método: efectivo'));
    expect(resumenCoincidenciaParecida(const {}), '');
  });

  group('encolarSaldarFiado fail-closed', () {
    test('con un payload de saldo ilegible en cola, NO encola '
        'otro cobro', () async {
      await _abrirDbVacia();
      await _insertarOpCruda(
          'saldar_fiado_suplemento', '{ilegible');
      await expectLater(
        encolarSaldarFiado(
            ventaId: 99,
            fecha: '2026-12-10',
            metodo: 'efectivo',
            monto: 100,
            moneda: 'CUP'),
        throwsA(isA<FiadoDuplicadoNoVerificable>()),
      );
      final ops = await LocalDb.instance.pendingOps();
      final saldos = ops
          .where((o) => o['tipo'] == 'saldar_fiado_suplemento')
          .toList();
      // Solo queda la op cruda sembrada: no se encoló otra.
      expect(saldos, hasLength(1));
      expect(jsonEncode(saldos.single['payload']), contains('ilegible'));
    });
  });
}
