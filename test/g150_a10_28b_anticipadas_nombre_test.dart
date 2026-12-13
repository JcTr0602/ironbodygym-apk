/// A10-28·b (Gestión 1.50) — `aplicarDeltaAnticipadas`
/// siembra el cubo del autor con su nombre REAL (del
/// directorio canónico de entrenadores), no con '':
/// con el nombre vacío, el título del aviso al cerrar
/// caía a «Sistema» y un uso de dinero anticipado de un
/// entrenador quedaba atribuido al sistema.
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
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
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

  test('A10-28·b · el cubo de la anticipada nace con el nombre del autor',
      () async {
    await LocalDb.instance.setMeta(
      'usuarios_apk',
      jsonEncode([
        {'telegram_id': _gabriel, 'nombre': 'Gabriel'},
        {'telegram_id': _dueno, 'nombre': 'Jc'},
      ]),
    );
    final a = AvisosActividad.instance;
    final tocados = await a.aplicarDeltaAnticipadas(
      {'entrega-1': (tid: _gabriel, resto: 500.0)},
      {'entrega-1': (tid: _gabriel, resto: 0.0)},
      miTid: _dueno,
    );
    expect(tocados, {'tid:$_gabriel'});
    final crudoAutor = await LocalDb.instance
        .getMeta('avisos_act_v2_autor_tid:$_gabriel');
    expect(crudoAutor, isNotNull);
    final cubo = jsonDecode(crudoAutor!) as Map<String, dynamic>;
    expect(cubo['nombre'], 'Gabriel');
    expect(cubo['ant'], 'completa');
  });
}
