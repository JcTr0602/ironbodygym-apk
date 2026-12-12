/// 1.50 (A3a-26): la bandeja resolvía el regalo de cumpleaños
/// con `regaloCumpleDelAnio` (clave año civil) pese a existir
/// el criterio por ocurrencia (P-GES-86): un regalo guardado
/// SOLO bajo la clave de ocurrencia no se anunciaba. Ahora
/// avisosWhatsappHoy usa ocurrenciaCumpleVigente +
/// regaloCumpleDeOcurrencia, como cumpleanos.dart y ficha.dart.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('regalo bajo clave de ocurrencia: la bandeja anuncia '
      '«Mes regalado»', () async {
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
    final hoy = hoyHabanaIso(); // cumpleaños hoy
    await db.insert('clientes', {
      'id': 91,
      'data': jsonEncode({
        'id': 91,
        'nombre': 'Cumple Hoy',
        'telefono': '58190091',
        'estado': 'activo',
        'pagado_hasta': '2027-06-01',
        'fecha_nacimiento': '1995-${hoy.substring(5)}',
      }),
      'sync_seq': 9100,
    });
    // El regalo vive SOLO bajo la clave de ocurrencia.
    await LocalDb.instance.setMeta(
        claveRegaloCumpleOcurrencia(91, hoy),
        jsonEncode({'anterior': '2026-12-01', 'nuevo': '2027-01-01'}));

    final avisos = await avisosWhatsappHoy();
    final cumple = avisos.where((a) => a['tipo'] == 'cumple').toList();
    expect(cumple, hasLength(1));
    expect(cumple.single['detalle'], contains('Mes regalado'));
    await db.close();
  });
}
