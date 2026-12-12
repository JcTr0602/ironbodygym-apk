/// 1.49 (A10-01·b) — fotoAnticipadas pide al espejo SOLO los
/// pagos de los ids que las entregas nombran (mirrorPorIds),
/// no el espejo entero de pagos. La foto resultante debe ser
/// LA MISMA que con la lectura completa:
/// - suma resto_sin_ids + montos de los ids aún no marcados
///   como entregados;
/// - un pago no nombrado por ninguna entrega no cuenta;
/// - un id nombrado que no existe en el espejo no cuenta;
/// - el id en forma textual canónica («11») casa igual que el
///   entero; la forma no canónica («11.0») no casaba antes
///   (la clave del mapa era el id entero) y no casa ahora.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/avisos_actividad.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _gabriel = 1403501391;

Future<void> _pago(int id, double monto, int entregado) async {
  final db = await LocalDb.instance.db;
  await db.insert('pagos', {
    'id': id,
    'data': jsonEncode({'id': id, 'monto': monto, 'entregado': entregado}),
    'sync_seq': 1,
  });
}

Future<void> _entrega(String uuid, String idsJson, double resto) async {
  final db = await LocalDb.instance.db;
  await db.insert('entregas_efectivo', {
    'op_uuid': uuid,
    'entrenador_telegram_id': _gabriel,
    'monto_entregado': 0,
    'fecha_habana': '2026-12-01',
    'creada_ts': '2026-12-01T10:00:00',
    'op_ids_json': idsJson,
    'resto_sin_ids': resto,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
  });

  setUp(() async {
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  test('suma solo los ids nombrados, sin marcar, que existen', () async {
    await _pago(11, 50, 0);
    await _pago(12, 70, 1); // ya entregado: no suma
    await _pago(99, 999, 0); // no nombrado: no suma
    await _entrega('e1', '[11, 12, 13]', 100); // 13 no existe
    final foto = await AvisosActividad.instance.fotoAnticipadas();
    expect(foto['e1']?.tid, _gabriel);
    expect(foto['e1']?.resto, 150);
  });

  test('id textual canónico casa; el no canónico no', () async {
    await _pago(11, 50, 0);
    await _entrega('e1', '["11"]', 0);
    await _entrega('e2', '[11.0]', 0);
    final foto = await AvisosActividad.instance.fotoAnticipadas();
    expect(foto['e1']?.resto, 50);
    expect(foto['e2']?.resto, 0);
  });

  test('op_ids_json en forma de mapa de listas', () async {
    await _pago(11, 50, 0);
    await _entrega('e1', '{"lote":[11]}', 5);
    final foto = await AvisosActividad.instance.fotoAnticipadas();
    expect(foto['e1']?.resto, 55);
  });
}
