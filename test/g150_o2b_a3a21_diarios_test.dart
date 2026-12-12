/// 1.50 (A3a-21): los lectores de dinero precortaban
/// `pagos_diarios` con mirrorFiltrado por `registrado_por`
/// crudo: un id que viajó como texto no casaba con el entero
/// y la gaveta infracuenta. Doctrina F1A-22: lectura completa
/// + filtro Dart normalizado (_diariosEspejoDe).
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
  test('diario con registrado_por en TEXTO cuenta en el '
      'pendiente y en los ids de arqueo', () async {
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
    const tid = 777;
    await db.insert('pagos_diarios', {
      'id': 71,
      'data': jsonEncode({
        'id': 71,
        'registrado_por': '$tid', // el id viajó como texto
        'total': 200,
        'entregado': 0,
        'fecha': '2026-11-05',
      }),
      'sync_seq': 7100,
    });
    await db.insert('pagos_diarios', {
      'id': 72,
      'data': jsonEncode({
        'id': 72,
        'registrado_por': 888, // de otro: no cuenta
        'total': 900,
        'entregado': 0,
        'fecha': '2026-11-05',
      }),
      'sync_seq': 7101,
    });

    expect(await pendienteEntrega(tid), 200);
    final ids = await idsPendienteArqueo(tid);
    expect(ids['pagos_diarios'], [71]);
    final foto = await fotoCobroParcial(tid);
    expect(foto.filas.map((f) => f.id), contains(71));
    await db.close();
  });
}
