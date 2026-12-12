// 1.50 · A2-20·C — AvisosEntrenadorService.guardar: la op y el
// reflejo optimista del espejo nacen en la misma transacción
// (sin estado «op sí, espejo no»).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque3.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtFalso(String email, int telegramId) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000dd',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    final docs = await Directory.systemTemp.createTemp('a220c_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
  });

  test('guardar deja op y espejo a la vez, con el mismo id', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    final sesion = jsonEncode({
      'access_token': _jwtFalso('jctr0602@ironbody.gym', 735772141),
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'refresh-de-mentira',
      'user': {
        'id': '00000000-0000-0000-0000-0000000000dd',
        'aud': 'authenticated',
        'email': 'jctr0602@ironbody.gym',
        'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
        'user_metadata': <String, dynamic>{},
        'created_at': '2024-01-01T00:00:00.000Z',
      },
    });
    await Supabase.instance.client.auth.setInitialSession(sesion);

    await AvisosEntrenadorService.instance.guardar(const AvisoEntrenador(
      id: 'aviso-a220c',
      titulo: 'Cierre temprano',
      mensaje: 'Hoy cerramos a las 18:00',
    ));
    final ops = await LocalDb.instance
        .opsDeTipo(kTipoOpUpsertAvisoEntrenador);
    expect(ops, hasLength(1));
    final payload =
        jsonDecode(ops.single['payload'] as String) as Map<String, dynamic>;
    expect(payload['id'], 'aviso-a220c');
    final espejo =
        await LocalDb.instance.allMirror('avisos_entrenadores');
    expect(espejo.map((f) => f['id']), contains('aviso-a220c'));
  });
}
