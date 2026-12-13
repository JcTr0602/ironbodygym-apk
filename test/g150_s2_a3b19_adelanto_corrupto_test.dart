// 1.50 (A3b-19): confirmación parcial — una fila de
// adelanto corrupta NO tumba la confirmación entera: se
// confirma el resto, el pago ligado al adelanto corrupto
// queda pendiente y su id queda fuera del payload.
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
  test('adelanto corrupto: se confirma el resto y su id no viaja',
      () async {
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

    await db.insert('pagos', {
      'id': 11,
      'data': jsonEncode({
        'id': 11,
        'monto': 2000,
        'metodo': 'efectivo',
        'entregado': 0,
        'fecha': '2026-11-05',
        'telegram_user_id': 777,
      }),
      'sync_seq': 1,
      'metodo': 'efectivo',
      'telegram_user_id': 777,
    });
    await db.insert('adelantos', {
      'id': 21,
      'data': jsonEncode({
        'id': 21,
        'en_pendiente': 1,
        'origen': 'caja_turno',
        'metodo': 'efectivo',
        'descuenta_a': 777,
      }),
      'sync_seq': 2,
    });
    // La fila corrupta: JSON ilegible.
    await db.insert('adelantos', {
      'id': 22,
      'data': 'no-es-json{',
      'sync_seq': 3,
    });

    final marcados = await confirmarEntregaPorIds(
      mensualIds: const [11],
      diarioIds: const [],
      adelantoIds: const [21, 22],
      entrenadorNombre: 'Entrenador',
      trainerTelegramId: 777,
    );

    expect(marcados['pagos'], [11],
        reason: 'las demás categorías se confirman');
    expect(marcados['adelantos'], [21],
        reason: 'solo el adelanto sano se cierra');
    final ops = await db.query('ops_queue',
        where: "tipo = 'confirmar_entrega'");
    expect(ops, hasLength(1));
    final payload =
        jsonDecode(ops.first['payload'] as String) as Map<String, dynamic>;
    expect(payload['adelanto_ids'], [21],
        reason: 'el id corrupto queda fuera del payload y '
            'su pago sigue pendiente');
    await db.close();
  });
}
