/// 1.50 (A3b-18): en `confirmarEntregaPorIds`, `revalidar`
/// leía pagos/diarios/servicios FUERA de la transacción que
/// marca y encola (ventana TOCTOU). Ahora revalida dentro de
/// `txn`, con los mismos predicados: el pago válido se marca
/// y viaja; el ya entregado no.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('revalidación en transacción: solo el pago pendiente '
      'se marca y viaja en la op', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    final db = await LocalDb.instance.db;
    var seq = 11100;
    Future<void> pago(int id, int entregado) async {
      await db.insert('pagos', {
        'id': id,
        'data': jsonEncode({
          'id': id,
          'monto': 2000,
          'metodo': 'efectivo',
          'entregado': entregado,
          'fecha': '2026-11-05',
          'telegram_user_id': 777,
        }),
        'sync_seq': seq++,
        'metodo': 'efectivo',
        'telegram_user_id': 777,
      });
    }

    await pago(11, 0);
    await pago(12, 1); // ya entregado: la revalidación lo corta

    final marcados = await confirmarEntregaPorIds(
      mensualIds: const [11, 12, 11], // duplicado: dedup previo
      diarioIds: const [],
      entrenadorNombre: 'Entrenador',
      trainerTelegramId: 777,
    );
    expect(marcados['pagos'], [11]);
    final ops = await db.query('ops_queue',
        where: "tipo = 'confirmar_entrega'");
    expect(ops, hasLength(1));
    final payload =
        jsonDecode(ops.first['payload'] as String) as Map<String, dynamic>;
    expect(payload['pago_ids'], [11]);
    await db.close();
  });
}
