/// 1.39 (H-08, decisión de Jc 2026-11-22): los contadores de
/// vencimiento de la principal — «Vencen hoy» y «Atrasados»
/// (≤30 y >30), alimentados por vencenHoy()/atrasados() de
/// negocio.dart y consumidos en home.dart res[0..2] — excluyen
/// las cuentas de prueba con el MISMO criterio de las bandejas
/// de avisos (esClienteDePrueba: ids 238/239/241 + rangos de
/// teléfono de banco 500000xx/510000xx).
///
/// Patrón de la casa (avisos_sin_pruebas_138_test): espejo
/// sembrado por filas `data` JSON, BD ffi propia.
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

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'test_contadores_sin_pruebas_139_test.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return await LocalDb.instance.db;
}

int _seq = 9300;

Future<void> _cliente(
    Database db, int id, String nombre, String tel, String? ph,
    {String? movil}) async {
  await db.insert('clientes', {
    'id': id,
    'data': jsonEncode({
      'id': id,
      'nombre': nombre,
      'telefono': tel,
      if (movil != null) 'movil': movil,
      'estado': 'activo',
      'pagado_hasta': ph,
    }),
    'sync_seq': _seq++,
  });
}

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

List<int> _ids(List<Map<String, dynamic>> filas) =>
    [for (final c in filas) (c['id'] as num).toInt()];

void main() {
  LocalDb.nombreArchivoDbForzado =
      'test_contadores_sin_pruebas_139_test.db';

  test('contadores de la principal: prueba vencida NO suma, real SÍ',
      () async {
    final db = await _abrirDbVacia();
    final hoyDt = DateTime.parse(hoyHabanaIso());
    final hoy = _iso(hoyDt);
    final hace5 = _iso(hoyDt.subtract(const Duration(days: 5)));
    final hace45 = _iso(hoyDt.subtract(const Duration(days: 45)));

    // — Cuentas de prueba en cada banda de vencimiento —
    // Vence hoy, cazada por rango de banco (id fuera del conjunto).
    await _cliente(db, 300, 'Prueba Banco Hoy', '50000010', hoy);
    // Vence hoy, cazada por id (238, teléfono de aspecto normal).
    await _cliente(db, 238, 'Laura López Lopez', '58662965', hoy);
    // Atrasada ≤30 por rango (móvil 510000xx).
    await _cliente(db, 301, 'Prueba Banco Atrasada', '53150998', hace5,
        movil: '51000037');
    // Atrasada ≤30 por id, SIN fecha (rama ph == null de atrasados).
    await _cliente(db, 241, 'Banco Pago', '50000001', null);
    // Atrasada >30 por id.
    await _cliente(db, 239, 'Banco de Pruebas', '50000000', hace45);

    // — Clientes reales en las mismas bandas —
    await _cliente(db, 150, 'Real Hoy', '53150150', hoy);
    await _cliente(db, 151, 'Real Atrasado', '53150151', hace5);
    await _cliente(db, 152, 'Real Atrasado 30', '53150152', hace45);
    await _cliente(db, 153, 'Real Sin Fecha', '53150153', null);

    final vh = await vencenHoy();
    final at = await atrasados(masDe30: false);
    final at30 = await atrasados(masDe30: true);

    // Vencen hoy: solo la real.
    expect(_ids(vh), [150],
        reason: 'las cuentas de prueba que vencen hoy no cuentan');
    // Atrasados ≤30 (incluye sin fecha): solo los reales.
    expect(_ids(at).toSet(), {151, 153},
        reason: 'prueba atrasada y prueba sin fecha fuera');
    // Atrasados >30: solo el real.
    expect(_ids(at30), [152],
        reason: 'la cuenta de prueba atrasada >30 no cuenta');

    // La pastilla del pilar Clientes comparte EXACTAMENTE estas
    // consultas (conteoInsigniaVencimientosDatos): sin avisados
    // vigentes, su cifra es vencen-hoy + atrasados de ambas
    // bandas, ya sin cuentas de prueba.
    expect(await conteoInsigniaVencimientosDatos(), 1 + 2 + 1);

    await db.close();
  });
}
