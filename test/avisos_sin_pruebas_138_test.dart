/// 1.38 (decisión de Jc 2026-11-20): las cuentas del entorno
/// de prueba del banco (238 «Laura López Lopez», 239 «Banco
/// de Pruebas», 241 «Banco Pago» + futuras por rangos de
/// teléfono 500000xx/510000xx) NO salen en la bandeja
/// «Avisos WhatsApp de Hoy» ni cuentan como cumpleañeros.
///
/// Patrón de la casa (avisos_protegido_h5_test): sesión null,
/// espejo sembrado por filas `data` JSON, BD ffi propia.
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

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath =
      p.join(dir, 'test_avisos_sin_pruebas_138_test.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return await LocalDb.instance.db;
}

int _seq = 9200;

Future<void> _espejo(
    Database db, String tabla, int id, Map<String, dynamic> data,
    {Map<String, Object?>? cols}) async {
  await db.insert(tabla, {
    'id': id,
    'data': jsonEncode(data),
    'sync_seq': _seq++,
    if (cols != null) ...cols,
  });
}

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

void main() {
  // BD propia de este archivo (modo paralelo).
  LocalDb.nombreArchivoDbForzado =
      'test_avisos_sin_pruebas_138_test.db';

  test('predicado puro: ids del conjunto y rangos de banco', () {
    // Por id, con teléfonos de aspecto normal.
    for (final id in [238, 239, 241]) {
      expect(
          esClienteDePrueba({'id': id, 'telefono': '58662965'}),
          isTrue,
          reason: 'id $id es cuenta de prueba');
    }
    // La 238 real: id en el conjunto, teléfono normal.
    expect(
        esClienteDePrueba({'id': 238, 'telefono': '58662965'}),
        isTrue);
    // Por rango de banco, con ids fuera del conjunto.
    expect(esClienteDePrueba({'id': 300, 'telefono': '50000000'}),
        isTrue);
    expect(esClienteDePrueba({'id': 301, 'movil': '51000037'}),
        isTrue);
    expect(
        esClienteDePrueba({'id': 302, 'telefono': '+53 50000012'}),
        isTrue);
    // Cliente real: id y teléfonos normales.
    expect(
        esClienteDePrueba(
            {'id': 150, 'telefono': '53150150', 'movil': '58191577'}),
        isFalse);
    // Id vecino fuera del conjunto, sin rango de banco.
    expect(esClienteDePrueba({'id': 240, 'telefono': '53150240'}),
        isFalse);
    // Sin id ni teléfono: no es de prueba.
    expect(esClienteDePrueba({'nombre': 'Nadie'}), isFalse);
  });

  test('bandeja: prueba fuera en vencido/cumple/recibo; real dentro',
      () async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      anonKey: 'dummy',
    );
    final db = await _abrirDbVacia();
    final hoy = hoyHabanaIso();
    final hoyDt = DateTime.parse(hoy);
    final vencido = _iso(hoyDt.subtract(const Duration(days: 5)));
    final futuro = _iso(hoyDt.add(const Duration(days: 30)));
    // Carnet AAMMDD con mes/día de hoy: cumple hoy.
    final carnetHoy = '95${hoyDt.month.toString().padLeft(2, '0')}'
        '${hoyDt.day.toString().padLeft(2, '0')}';

    Future<void> cliente(int id, String nombre, String tel,
        String ph,
        {String estado = 'activo', String? carnet}) async {
      await _espejo(db, 'clientes', id, {
        'id': id,
        'nombre': nombre,
        'telefono': tel,
        'estado': estado,
        'pagado_hasta': ph,
        if (carnet != null) 'carnet': carnet,
      });
    }

    Future<void> pago(int id, int cid) async {
      await _espejo(db, 'pagos', id, {
        'id': id,
        'cliente_id': cid,
        'fecha': hoy,
        'monto': 2000,
        'metodo': 'efectivo',
      }, cols: {'fecha': hoy});
    }

    // — Cuentas de prueba —
    // 239 vencida (teléfono de banco).
    await cliente(239, 'Banco de Pruebas', '50000000', vencido);
    // 238 cumple hoy (teléfono normal: la caza el id).
    await cliente(238, 'Laura López Lopez', '58662965', futuro,
        carnet: carnetHoy);
    // 241 inactiva con pago hoy: solo la resuelve el fallback
    // por id de clienteDeRecibo.
    await cliente(241, 'Banco Pago', '50000001', futuro,
        estado: 'inactivo');
    await pago(41, 241);

    // — Clientes reales —
    await cliente(150, 'Real Vencido', '53150150', vencido);
    await cliente(151, 'Real Cumple', '53150151', futuro,
        carnet: carnetHoy);
    await cliente(152, 'Real Recibo', '53150152', futuro);
    await pago(52, 152);
    // Real inactivo con pago hoy: su recibo SÍ sale (era el
    // caso del fallback antes de esta exclusión).
    await cliente(153, 'Real Inactivo Recibo', '53150153', futuro,
        estado: 'inactivo');
    await pago(53, 153);

    // — Cola pendiente —
    // pago_mensual de la 241 aún en cola: sin recibo.
    await db.insert('ops_queue', {
      'op_uuid': 'op-pago-241',
      'tipo': 'pago_mensual',
      'payload': jsonEncode({
        'cliente_id': 241,
        'fecha': hoy,
        'monto': 2000,
        'metodo': 'efectivo',
        'periodo': 'mensual',
        'meses': 1,
      }),
      'estado': 'pendiente',
      'creada_ts': '${hoy}T08:00:00.000-05:00',
      'telegram_id': 735772141,
    });
    // Inscripción de banco en cola (tel 510000xx): sin recibo.
    await db.insert('ops_queue', {
      'op_uuid': 'op-insc-banco',
      'tipo': 'inscribir',
      'payload': jsonEncode({
        'nombre': 'Prueba Banco Nueva',
        'telefono': '51000037',
        'fecha': hoy,
        'monto': 2000,
        'metodo_pago': 'efectivo',
        'periodo': 'mensual',
        'meses': 1,
      }),
      'estado': 'pendiente',
      'creada_ts': '${hoy}T08:05:00.000-05:00',
      'telegram_id': 735772141,
    });
    // Inscripción real en cola: su recibo SÍ sale.
    await db.insert('ops_queue', {
      'op_uuid': 'op-insc-real',
      'tipo': 'inscribir',
      'payload': jsonEncode({
        'nombre': 'Clienta Real Cola',
        'telefono': '53150999',
        'fecha': hoy,
        'monto': 2000,
        'metodo_pago': 'efectivo',
        'periodo': 'mensual',
        'meses': 1,
      }),
      'estado': 'pendiente',
      'creada_ts': '${hoy}T08:10:00.000-05:00',
      'telegram_id': 735772141,
    });

    final avisos = await avisosWhatsappHoy();

    // Ningún aviso de cuenta de prueba, en ninguna sección.
    for (final a in avisos) {
      expect(kIdsClientesPrueba.contains(a['cliente_id']), isFalse,
          reason: 'aviso de prueba filtrado: $a');
      expect(
          a['nombre'],
          isNot(isIn([
            'Banco de Pruebas',
            'Laura López Lopez',
            'Banco Pago',
            'Prueba Banco Nueva',
          ])),
          reason: 'aviso de prueba por nombre: $a');
    }
    expect(
        avisos.where((a) => a['tipo'] == 'recibo').length, 3,
        reason: 'solo los recibos reales: espejo 152, espejo '
            'inactivo 153 e inscripción en cola');

    // El cliente real aparece en sus tres secciones.
    expect(
        avisos.any((a) =>
            a['tipo'] == 'vencido' && a['cliente_id'] == 150),
        isTrue);
    expect(
        avisos.any((a) =>
            a['tipo'] == 'cumple' && a['cliente_id'] == 151),
        isTrue);
    expect(
        avisos.any((a) =>
            a['tipo'] == 'recibo' && a['cliente_id'] == 152),
        isTrue);
    expect(
        avisos.any((a) =>
            a['tipo'] == 'recibo' && a['cliente_id'] == 153),
        isTrue);
    expect(
        avisos.any((a) =>
            a['tipo'] == 'recibo' &&
            a['nombre'] == 'Clienta Real Cola'),
        isTrue);
    await db.close();
  });

  test('cumpleanosHoyCount no cuenta las cuentas de prueba',
      () async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      anonKey: 'dummy',
    );
    final db = await _abrirDbVacia();
    final hoyDt = DateTime.parse(hoyHabanaIso());
    final futuro = _iso(hoyDt.add(const Duration(days: 30)));
    final carnetHoy = '95${hoyDt.month.toString().padLeft(2, '0')}'
        '${hoyDt.day.toString().padLeft(2, '0')}';
    await _espejo(db, 'clientes', 238, {
      'id': 238,
      'nombre': 'Laura López Lopez',
      'telefono': '58662965',
      'estado': 'activo',
      'pagado_hasta': futuro,
      'carnet': carnetHoy,
    });
    await _espejo(db, 'clientes', 151, {
      'id': 151,
      'nombre': 'Real Cumple',
      'telefono': '53150151',
      'estado': 'activo',
      'pagado_hasta': futuro,
      'carnet': carnetHoy,
    });
    expect(await cumpleanosHoyCount(), 1);
    await db.close();
  });
}
