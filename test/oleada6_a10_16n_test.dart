/// Oleada 6 · A10-16·n — leerUsuariosApk: la lectura
/// compartida del meta `usuarios_apk` decodifica una
/// sola vez para las tres pantallas (Auditoría por
/// persona, Auditoría silenciosa, Editar incidencia),
/// que conservan sus filtros propios.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/usuarios_apk.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _dbNombre = 'test_oleada6_a10_16n.db';

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  try {
    await File(p.join(dir, _dbNombre)).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = _dbNombre;

  setUp(() async {
    await _bdVacia();
  });

  test('sin meta -> lista vacía', () async {
    expect(await leerUsuariosApk(), isEmpty);
  });

  test('meta vacío -> lista vacía', () async {
    await LocalDb.instance.setMeta('usuarios_apk', '');
    expect(await leerUsuariosApk(), isEmpty);
  });

  test('decodifica las filas como mapas', () async {
    await LocalDb.instance.setMeta('usuarios_apk',
        '[{"id":"u1","telegram_id":111,"nombre":"Duany","username":"duany","activo":true},'
        '{"id":"u2","telegram_id":222,"nombre":"Gabriel","username":"gabriel","activo":false}]');
    final filas = await leerUsuariosApk();
    expect(filas, hasLength(2));
    expect(filas[0]['nombre'], 'Duany');
    expect(filas[0]['telegram_id'], 111);
    expect(filas[1]['activo'], false);
  });

  test('contenido ilegible LANZA (cada pantalla decide)', () async {
    await LocalDb.instance.setMeta('usuarios_apk', 'esto no es json');
    await expectLater(leerUsuariosApk(), throwsA(anything));
  });
}
