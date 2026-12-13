/// A10-27·b (Gestión 1.50) — el estado local de avisos de
/// actividad con un campo de tipo corrupto (`vistos` como
/// texto en la cabecera v2) ya no tumba la lectura entera:
/// los autores acumulados sobreviven y el campo corrupto
/// se lee como mapa vacío. Antes, el cast `as Map?`
/// lanzaba, `_leerEstado` devolvía el estado vacío y el
/// siguiente guardado reescribía la cabecera sin los
/// autores previos (se perdían los avisos sin ver).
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
const _duany = 969869611;

Map<String, dynamic> _pago({required int tid, required String nombre}) => {
      'telegram_user_id': tid,
      'registrado_por': nombre,
      'cliente_id': 900,
      'monto': 4000,
      'anulado': false,
    };

Future<Map<String, dynamic>> _estado() async {
  final cabCruda = await LocalDb.instance.getMeta('avisos_act_v2_cab');
  final cab = jsonDecode(cabCruda!) as Map<String, dynamic>;
  final autores = <String, dynamic>{};
  for (final c in (cab['claves'] as List? ?? const [])) {
    final crudoAutor =
        await LocalDb.instance.getMeta('avisos_act_v2_autor_$c');
    if (crudoAutor != null && crudoAutor.isNotEmpty) {
      autores['$c'] = jsonDecode(crudoAutor);
    }
  }
  return {'autores': autores, 'vistos': cab['vistos']};
}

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

  test('A10-27·b · vistos corrupto en la cabecera no pierde los autores',
      () async {
    final a = AvisosActividad.instance;
    await a.registrarFilas('pagos', [
      (id: 1, fila: _pago(tid: _gabriel, nombre: 'Gabriel'), existia: false),
    ], miTid: _dueno);
    var est = await _estado();
    expect((est['autores'] as Map).keys, contains('tid:$_gabriel'));

    // Corrupción local: «vistos» queda como texto.
    final cabCruda = await LocalDb.instance.getMeta('avisos_act_v2_cab');
    final cab = jsonDecode(cabCruda!) as Map<String, dynamic>;
    cab['vistos'] = 'basura-corrupta';
    await LocalDb.instance
        .setMeta('avisos_act_v2_cab', jsonEncode(cab));

    // La siguiente corrida lee el estado: Gabriel sobrevive
    // y Duany se suma; «vistos» se normaliza a mapa.
    await a.registrarFilas('pagos', [
      (id: 2, fila: _pago(tid: _duany, nombre: 'Duany'), existia: false),
    ], miTid: _dueno);
    est = await _estado();
    final autores = est['autores'] as Map<String, dynamic>;
    expect(autores.keys, containsAll(['tid:$_gabriel', 'tid:$_duany']));
    expect(est['vistos'], isA<Map>());
  });
}
