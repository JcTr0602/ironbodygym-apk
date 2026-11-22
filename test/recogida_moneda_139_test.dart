/// 1.39 · G-B-07 (caza G-B de dinero y sync) — la recogida
/// restaurada desde el PAYLOAD de su op de registro conserva
/// su moneda.
///
/// La rama: `restaurarEntregaEfectivoDesdeEspejo` reconstruye
/// la fila del libro `entregas_efectivo` desde el payload de
/// la op `liquidar_entrega_efectivo` cuando el espejo aún no
/// la tiene (la anulación se canceló o el servidor la rechazó
/// antes del primer pull que la baja). Esa rama NO escribía
/// la clave `moneda`: la fila nacía con el DEFAULT 'CUP' de
/// la columna y una recogida USD inflaba el pendiente CUP y
/// desaparecía del USD (la contribución del libro se reparte
/// por la moneda de cada fila). La rama gemela, desde el
/// espejo, sí la conserva desde la 1.38.
///
/// Qué fija:
/// - USD: payload con moneda 'USD' → la fila restaurada es
///   USD, contribuye al libro USD y NO al CUP.
/// - CUP explícita: payload con 'CUP' → fila CUP.
/// - Legado: payload SIN clave moneda (ops anteriores a la
///   pieza 1.38) → fila CUP (el libro de entonces era CUP).
/// - Normalización: 'usd' en minúsculas → 'USD' (monedaDe,
///   el normalizador canónico de la casa).
///
/// Arnés: BD real de test (sqflite ffi) como adelantos_m1;
/// la siembra de la op y de la fila anulada sigue el patrón
/// del test M3 de argon137_dinero.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _tid = 111;
const _dueno = 735772141;

Future<void> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _limpiar() async {
  final db = await LocalDb.instance.db;
  for (final t in [
    'ops_queue',
    'entregas_efectivo',
    'espejo_entregas_efectivo',
    'espejo_entregas_efectivo_usd',
  ]) {
    try {
      await db.delete(t);
    } catch (_) {}
  }
}

/// Siembra el escenario G-B-07: la op de registro VIVA en la
/// cola (estado aplicada: el servidor la tiene, el espejo
/// simplemente va detrás) y la fila local en su forma
/// ANULADA (la anulación se escribió optimista), sin fila en
/// ningún espejo. Devuelve el op_uuid.
Future<String> _sembrarRegistroSinEspejo({
  required String uuid,
  required Map<String, dynamic> payload,
  required double monto,
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': kTipoOpLiquidarEntrega,
    'payload': jsonEncode(payload),
    'estado': 'aplicada',
    'creada_ts': '2026-11-19T10:00:00-05:00',
  });
  await db.insert('entregas_efectivo', {
    'op_uuid': uuid,
    'entrenador_telegram_id': _tid,
    'monto_entregado': monto,
    'fecha_habana': '2026-11-19',
    'autor_dueno_id': _dueno,
    'creada_ts': '2026-11-19T10:00:00-05:00',
    'op_ids_json': '{"pagos":[],"pagos_diarios":[],'
        '"ventas_suplementos":[],"servicio_ventas":[]}',
    'resto_sin_ids': 0,
  });
  return uuid;
}

Future<Map<String, dynamic>> _filaLibro(String uuid) async {
  final db = await LocalDb.instance.db;
  final filas = await db.query('entregas_efectivo',
      where: 'op_uuid = ?', whereArgs: [uuid]);
  expect(filas, hasLength(1),
      reason: 'la recogida viva se reconstruye, no se borra');
  return filas.single;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _abrirDbVacia();
  });

  test('G-B-07 · la recogida USD restaurada del payload '
      'renace USD y descuenta del libro USD, no del CUP',
      () async {
    await _limpiar();
    // Anticipada USD: sin ids, el resto es el monto entero —
    // la contribución del libro es directamente observable
    // por moneda.
    final payload = payloadLiquidarEntrega(
      entrenadorTelegramId: _tid,
      montoEntregado: 120,
      fechaHoraHabana: '2026-11-19T10:00:00-05:00',
      autorDuenoId: _dueno,
      restoSinIds: 120,
      anticipada: true,
      moneda: 'USD',
    );
    final uuid = await _sembrarRegistroSinEspejo(
        uuid: 'gb07-usd', payload: payload, monto: 120);
    await LocalDb.instance
        .restaurarEntregaEfectivoDesdeEspejo(uuid);
    final fila = await _filaLibro(uuid);
    expect(fila['moneda'], 'USD',
        reason: 'la fila reconstruida del payload conserva '
            'la moneda de su op de registro');
    expect(LocalDb.monedaDe(fila), 'USD');
    expect(await contribucionLibroC1(_tid, moneda: 'USD'), 120,
        reason: 'el resto USD descuenta del pendiente USD');
    expect(await contribucionLibroC1(_tid), 0,
        reason: 'nada de la recogida USD infla el libro CUP');
  });

  test('G-B-07 · la recogida CUP restaurada del payload '
      'sigue CUP y descuenta del libro CUP', () async {
    await _limpiar();
    final payload = payloadLiquidarEntrega(
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      fechaHoraHabana: '2026-11-19T10:00:00-05:00',
      autorDuenoId: _dueno,
      restoSinIds: 5000,
      anticipada: true,
      moneda: 'CUP',
    );
    final uuid = await _sembrarRegistroSinEspejo(
        uuid: 'gb07-cup', payload: payload, monto: 5000);
    await LocalDb.instance
        .restaurarEntregaEfectivoDesdeEspejo(uuid);
    final fila = await _filaLibro(uuid);
    expect(fila['moneda'], 'CUP');
    expect(await contribucionLibroC1(_tid), 5000);
    expect(await contribucionLibroC1(_tid, moneda: 'USD'), 0);
  });

  test('G-B-07 · payload legado SIN moneda (anterior a la '
      'pieza 1.38) restaura como CUP', () async {
    await _limpiar();
    // payloadLiquidarEntrega sin el parámetro moneda no
    // emite la clave: es la forma de las ops viejas.
    final payload = payloadLiquidarEntrega(
      entrenadorTelegramId: _tid,
      montoEntregado: 3000,
      fechaHoraHabana: '2026-11-19T10:00:00-05:00',
      autorDuenoId: _dueno,
      opIds: const {
        'pagos': [501],
        'pagos_diarios': [],
        'ventas_suplementos': [],
        'servicio_ventas': [],
      },
      restoSinIds: 0,
    );
    expect(payload.containsKey('moneda'), isFalse,
        reason: 'la siembra es la forma legada, sin clave');
    final uuid = await _sembrarRegistroSinEspejo(
        uuid: 'gb07-legado', payload: payload, monto: 3000);
    await LocalDb.instance
        .restaurarEntregaEfectivoDesdeEspejo(uuid);
    final fila = await _filaLibro(uuid);
    expect(fila['moneda'], 'CUP',
        reason: 'sin moneda en el payload, el libro de '
            'entonces era CUP y así se restaura');
    final ids = idsDeFilaEntregaC1(fila);
    expect(ids?['pagos'], [501],
        reason: 'la reconstrucción conserva los ids del '
            'payload, como fijó M3');
  });

  test('G-B-07 · la moneda del payload se normaliza '
      '(minúsculas → USD)', () async {
    await _limpiar();
    final payload = payloadLiquidarEntrega(
      entrenadorTelegramId: _tid,
      montoEntregado: 50,
      fechaHoraHabana: '2026-11-19T10:00:00-05:00',
      autorDuenoId: _dueno,
      restoSinIds: 50,
      anticipada: true,
      moneda: 'USD',
    );
    payload['moneda'] = 'usd';
    final uuid = await _sembrarRegistroSinEspejo(
        uuid: 'gb07-minusculas', payload: payload, monto: 50);
    await LocalDb.instance
        .restaurarEntregaEfectivoDesdeEspejo(uuid);
    final fila = await _filaLibro(uuid);
    expect(fila['moneda'], 'USD',
        reason: 'monedaDe normaliza a la forma canónica, '
            'como en la rama del espejo');
  });
}
