/// 1.50 (A3a-27): las vías teléfono/FTS/typos de
/// `buscarClientes` exigían `estado == 'activo'` literal
/// mientras la vía de carnet (vía _activos/mirrorPorEstado)
/// acepta estado ausente como activo legado. Un cliente
/// legado sin estado era visible en listas e invisible al
/// buscar: riesgo de duplicado al inscribir.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  LocalDb.nombreArchivoDbForzado = 'test_g150_o2b_a3a27.db';

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  });

  setUp(() async {
    final dir = await getDatabasesPath();
    for (final suf in ['', '-wal', '-shm']) {
      try {
        await File(p.join(dir, 'test_g150_o2b_a3a27.db$suf')).delete();
      } catch (_) {}
    }
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    // Cliente legado SIN estado y otro eliminado (control).
    await LocalDb.instance.upsertMirror('clientes', 1, {
      'id': 1,
      'nombre': 'Legado Sin Estado',
      'telefono': '55556666',
      'pagado_hasta': '2027-01-01',
    }, 101);
    await LocalDb.instance.upsertMirror('clientes', 2, {
      'id': 2,
      'nombre': 'Legado Eliminado',
      'estado': 'eliminado',
      'telefono': '55557777',
      'pagado_hasta': '2027-01-01',
    }, 102);
  });

  test('por teléfono: el legado sin estado aparece; el '
      'eliminado no', () async {
    final r = await buscarClientes('55556666');
    expect(r.map((c) => c['id']), contains(1));
    final r2 = await buscarClientes('55557777');
    expect(r2.map((c) => c['id']), isNot(contains(2)));
  });

  test('por nombre (FTS): el legado sin estado aparece',
      () async {
    final r = await buscarClientes('Legado Sin');
    expect(r.map((c) => c['id']), contains(1));
    expect(r.map((c) => c['id']), isNot(contains(2)));
  });
}
