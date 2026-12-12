/// 1.50 (A3b-29): casts duros `as num?`/`as num` en
/// _servicioVentasNetas, resumenIngresosDia y
/// mediciones_cliente.dart: un número serializado como texto
/// tumbaba el cálculo entero. Ahora lectura tolerante
/// (intTol / parseNumeroTolerante) con omisión controlada.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/mediciones_cliente.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('serie/deltas/resumen de mediciones con números en '
      'texto: no lanzan y calculan', () {
    final mediciones = <Map<String, dynamic>>[
      {
        'fecha_medicion': '2026-11-05',
        'medidas': {'peso_kg': '80.5'},
      },
      {
        'fecha_medicion': '2026-10-05',
        'medidas': {'peso_kg': '82'},
      },
    ];
    final serie = serieMedicion(mediciones, 'peso_kg');
    expect(serie.map((p) => p.valor), [82, 80.5]);
    expect(deltasUltimaMedicion(mediciones)['peso_kg'], -1.5);
    final r = resumenUltimaMedida(mediciones);
    expect(r?.peso, 80.5);
    expect(r?.delta, -1.5);
  });

  test('resumenIngresosDia con reverso_de en texto no revienta '
      'y el reverso excluye su venta', () async {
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
    var seq = 15100;
    Future<void> servicio(int id, Map<String, dynamic> extra) async {
      await db.insert('servicio_ventas', {
        'id': id,
        'data': jsonEncode({
          'id': id,
          'precio_unitario': 100,
          'cantidad': 1,
          'fecha': '2026-11-05',
          'metodo': 'efectivo',
          ...extra,
        }),
        'sync_seq': seq++,
        'fecha': '2026-11-05',
      });
    }

    await servicio(1, {});
    await servicio(2, {'reverso_de': '1'}); // reverso en texto

    final r = await resumenIngresosDia('2026-11-05');
    expect(r.servicios, 0); // la 1 quedó revertida por la 2
    expect(r.movimientos, 0);
    await db.close();
  });
}
