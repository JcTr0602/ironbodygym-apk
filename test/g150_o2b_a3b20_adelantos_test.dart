/// 1.50 (A3b-20, residuo de F1A-04): `confirmarEntregaPorIds`
/// cerraba `adelantoIds` tal como llegaban: sin dedup, sin
/// revalidar en_pendiente/método/gaveta/overlay, fuera de
/// `marcados` y con la lista cruda en el payload. Ahora se
/// deduplican y revalidan como las demás categorías.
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
  test('adelantos: dedup + revalidación (en_pendiente, método, '
      'gaveta); el payload lleva la lista validada', () async {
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
    var seq = 12100;
    Future<void> adelanto(int id, Map<String, dynamic> extra) async {
      await db.insert('adelantos', {
        'id': id,
        'data': jsonEncode({
          'id': id,
          'monto': 500,
          'en_pendiente': 1,
          'origen': 'caja_turno',
          'metodo': 'efectivo',
          'descuenta_a': 777,
          ...extra,
        }),
        'sync_seq': seq++,
      });
    }

    await adelanto(21, {}); // válido
    await adelanto(22, {'en_pendiente': 0}); // ya cerrado
    await adelanto(23, {'metodo': 'transferencia'}); // no gaveta
    await adelanto(24, {'descuenta_a': 888}); // de otro

    final marcados = await confirmarEntregaPorIds(
      mensualIds: const [],
      diarioIds: const [],
      adelantoIds: const [21, 21, 22, 23, 24],
      entrenadorNombre: 'Entrenador',
      trainerTelegramId: 777,
    );
    expect(marcados['adelantos'], [21]);
    final ops = await db.query('ops_queue',
        where: "tipo = 'confirmar_entrega'");
    final payload =
        jsonDecode(ops.first['payload'] as String) as Map<String, dynamic>;
    expect(payload['adelanto_ids'], [21]);
    final filas = await LocalDb.instance.allMirror('adelantos');
    expect(filas.firstWhere((a) => a['id'] == 21)['en_pendiente'], 0);
    expect(filas.firstWhere((a) => a['id'] == 23)['en_pendiente'], 1);
    await db.close();
  });
}
