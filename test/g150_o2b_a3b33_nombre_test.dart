/// 1.50 (A3b-33): en `pagosPendientesDetalle`, las
/// mensualidades rotulaban entrenador_nombre con el
/// `registrado_por` crudo de la fila (y diarios/suplementos
/// ignoraban el mapa), pese a que la función ya carga
/// nombresPorTid y los servicios sí lo usan. Unificado: el
/// rótulo es el nombre canónico por tid.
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
  test('mensualidad: el rótulo es el nombre canónico de '
      'usuarios_apk, no el registrado_por crudo', () async {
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
    await LocalDb.instance.setMeta(
        'usuarios_apk',
        jsonEncode([
          {'telegram_id': 777, 'nombre': 'Nombre Canonico'},
        ]));
    await db.insert('pagos', {
      'id': 61,
      'data': jsonEncode({
        'id': 61,
        'monto': 2000,
        'metodo': 'efectivo',
        'entregado': 0,
        'fecha': '2026-11-05',
        'telegram_user_id': 777,
        'registrado_por': 'Nombre Viejo',
      }),
      'sync_seq': 6100,
      'metodo': 'efectivo',
      'telegram_user_id': 777,
    });

    final detalle = await pagosPendientesDetalle();
    final mensual =
        detalle.firstWhere((d) => d['tipo'] == 'mensual');
    expect(mensual['entrenador_nombre'], 'Nombre Canonico');
    await db.close();
  });
}
