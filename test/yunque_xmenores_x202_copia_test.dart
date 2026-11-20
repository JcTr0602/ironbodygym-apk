/// Y4 · X2-02 (BAJA): `exportarCopiaFria()` no verificaba rol —
/// la guarda «exportar la BD solo el dueño» (regla de Jc) vivía
/// solo en el `build` de las pantallas llamadoras. La corrección
/// pone la guarda DENTRO de `exportarCopiaFria()`: un no-dueño
/// rebota con StateError («Exportar la BD es solo el dueño.»,
/// el mismo aviso de la puerta de Copia de seguridad) y no se
/// crea ningún archivo; el dueño exporta como antes y la copia
/// automática (que ya verifica el rol antes de llamar) no se
/// rompe.
///
/// Rojo en la base: con sesión de entrenador la exportación
/// completaba y devolvía un archivo.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/copia_seguridad.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _sesionFalsa(String email) async {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000e6',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'provider': 'email'},
  });
  final sesion = jsonEncode({
    'access_token': '$header.$payload.firma-de-mentira',
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e6',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

Future<void> _abrirDbVacia() async {
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'test_yunque_xmenores_x202.db');
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File('$dbPath$suf').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  LocalDb.nombreArchivoDbForzado = 'test_yunque_xmenores_x202.db';
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    docs = await Directory.systemTemp.createTemp('x202_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
  });

  test('X2-02: un entrenador NO puede exportar la copia fría',
      () async {
    await _abrirDbVacia();
    await _sesionFalsa('gabriel@ironbody.local');
    final manuales = Directory(p.join(docs.path, 'copias_manuales'));
    final antes =
        await manuales.exists() ? await manuales.list().length : 0;
    await expectLater(
      exportarCopiaFria(),
      throwsA(isA<StateError>().having((e) => e.message, 'message',
          contains('solo el dueño'))),
      reason: 'la guarda de rol vive en exportarCopiaFria, '
          'no solo en las pantallas',
    );
    final despues =
        await manuales.exists() ? await manuales.list().length : 0;
    expect(despues, antes, reason: 'el rebote no crea ningún archivo');
  });

  test('X2-02: el dueño exporta como antes', () async {
    await _abrirDbVacia();
    await _sesionFalsa('jc@ironbody.local');
    final destino = await exportarCopiaFria();
    expect(await destino.exists(), isTrue);
    expect(p.basename(p.dirname(destino.path)), 'copias_manuales');
  });

}
