/// 1.39 (Argón M1-03a): la principal leía «pagaron el
/// mes» con la variante de NominaCalc que devuelve 0
/// ante un error de lectura — un fallo de SQLite se
/// asentaba como «nadie pagó» y, con el neto en ≤ 0, la
/// Zona 3 («Tu mes») ni se construía. La corrección usa
/// la variante SEGURA (null = no leído) y Home conserva
/// la última cifra buena marcando la fuente.
///
/// Este archivo caza el CONTRATO en que se apoya la
/// corrección: con la lectura rota, la variante segura
/// devuelve null y la simple devuelve 0 (indistinguibles
/// en la base a ojos de Home). El cableado de Home
/// (null → conservar + marcar + no esconder la zona) se
/// verificó por lectura de código: su estado es privado
/// y no admite inyección del fallo desde fuera.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/nomina_calc.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'test_argon_m1_03_test.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return await LocalDb.instance.db;
}

void main() {
  LocalDb.nombreArchivoDbForzado = 'test_argon_m1_03_test.db';

  test(
      'M1-03a: sin pagos, la Segura devuelve 0 (cero real, '
      'no error)', () async {
    final db = await _abrirDbVacia();
    expect(
        await NominaCalc.clientesQuePagaronElMesSeguro('2026-11'),
        0);
    await db.close();
  });

  test(
      'M1-03a: con la lectura rota, la Segura devuelve '
      'null y la simple 0 — el fallo no se disfraza de '
      '«nadie pagó»', () async {
    final db = await _abrirDbVacia();
    await db.execute('DROP TABLE pagos');
    expect(
        await NominaCalc.clientesQuePagaronElMesSeguro('2026-11'),
        isNull,
        reason: 'null es la señal «no leído» que Home '
            'ahora respeta conservando la última cifra');
    expect(await NominaCalc.clientesQuePagaronElMes('2026-11'), 0,
        reason: 'la variante simple sigue devolviendo 0 '
            'ante el error: era la que la principal usaba');
    await db.close();
  });
}
