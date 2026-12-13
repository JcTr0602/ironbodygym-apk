/// OLEADA 6 · A10-03·b — el estado de AvisosActividad deja
/// el JSON único reescrito entero por página: pasa a
/// cabecera acotada + una fila meta por autor, con
/// migración del estado v1 conservándolo íntegro.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/avisos_actividad.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _dueno = 735772141;
const _gabriel = 1403501391;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('ironbody/recordatorios'),
      (call) async => null,
    );
  });

  setUp(() async {
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  test('migración v1→v2: el estado se conserva y la meta vieja se vacía',
      () async {
    final v1 = {
      'usuario': '$_dueno',
      'autores': {
        'tid:$_gabriel': {
          'nombre': 'Gabriel',
          'pagos': [
            {'id': 5, 'c': 900},
          ],
          'insc': 2,
          'ant': null,
          'desde': '2026-12-01T08:00:00.000',
        },
      },
      'vistos': <String, dynamic>{},
    };
    await LocalDb.instance
        .setMeta('avisos_act_estado_v1', jsonEncode(v1));
    final n = await AvisosActividad.instance.autoresSinVer();
    // autoresSinVer usa la sesión (sin telegram id en test
    // puede dar 0); la migración se fuerza registrando.
    await AvisosActividad.instance.registrarFilas('pagos', [
      (
        id: 6,
        fila: {
          'telegram_user_id': _gabriel,
          'registrado_por': 'Gabriel',
          'cliente_id': 901,
          'monto': 100,
          'anulado': false,
        },
        existia: false,
      ),
    ], miTid: _dueno);
    final vieja =
        await LocalDb.instance.getMeta('avisos_act_estado_v1');
    expect(vieja ?? '', isEmpty);
    final filaAutor = await LocalDb.instance
        .getMeta('avisos_act_v2_autor_tid:$_gabriel');
    final cubo = jsonDecode(filaAutor!) as Map<String, dynamic>;
    // El pago migrado (5) y el nuevo (6) conviven; insc se
    // conserva de la migración.
    expect((cubo['pagos'] as List).length, 2);
    expect(cubo['insc'], 2);
    expect(n, isA<int>());
  });

  test('guardar por autor no reescribe la fila de otro autor', () async {
    final a = AvisosActividad.instance;
    await a.registrarFilas('pagos', [
      (
        id: 1,
        fila: {
          'telegram_user_id': _gabriel,
          'registrado_por': 'Gabriel',
          'cliente_id': 900,
          'monto': 100,
          'anulado': false,
        },
        existia: false,
      ),
    ], miTid: _dueno);
    final antes = await LocalDb.instance
        .getMeta('avisos_act_v2_autor_tid:$_gabriel');
    await a.registrarFilas('pagos', [
      (
        id: 2,
        fila: {'cliente_id': 900, 'monto': 100},
        existia: false,
      ),
    ], miTid: _dueno);
    final despues = await LocalDb.instance
        .getMeta('avisos_act_v2_autor_tid:$_gabriel');
    expect(despues, antes);
    final sistema = await LocalDb.instance
        .getMeta('avisos_act_v2_autor_$claveAutorSistema');
    expect(sistema, isNotNull);
    expect((jsonDecode(sistema!) as Map)['pagos'] as List, hasLength(1));
  });
}
