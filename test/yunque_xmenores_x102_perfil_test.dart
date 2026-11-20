/// Y4 · X1-02 (BAJA): la pierna de perfil (móvil/carnet del staff)
/// sube directa a Supabase y su fallo se tragaba en silencio:
/// `_syncPerfilToSupabase` hacía `catch (_) { return false; }` y el
/// llamador de sync.dart ignoraba el bool. La corrección deja el
/// fallo en AppLog (`perfil` / `perfil_sync_fallo`) para que
/// Salud/bitácora lo vea; la semántica de la subida no cambia
/// (sigue devolviendo false y la marca `perfil_sucio` queda puesta
/// para el reintento de la próxima corrida).
///
/// Rojo en la base: ningún evento `perfil_sync_fallo` aparece en
/// la bitácora tras un intento fallido contra un servidor caído.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/app_log.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:io';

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

Future<Map<String, dynamic>?> _esperarEvento(String evento) async {
  for (var i = 0; i < 40; i++) {
    final filas = await AppLog.eventosRecientes(limite: 200);
    for (final f in filas) {
      if (f['evento'] == evento) return f;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return null;
}

void main() {
  LocalDb.nombreArchivoDbForzado = 'test_yunque_xmenores_x102.db';
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => Directory.systemTemp.path);
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
    final dir = await getDatabasesPath();
    for (final suf in ['', '-wal', '-shm']) {
      try {
        await File(p.join(dir, 'test_yunque_xmenores_x102.db$suf')).delete();
      } catch (_) {}
    }
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  test('X1-02: el fallo de la pierna de perfil queda en AppLog y '
      'la marca de pendiente sobrevive', () async {
    await _sesionFalsa('gabriel@ironbody.local');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('perfil_movil_gabriel', '51234567');
    await prefs.setBool('perfil_sucio_gabriel', true);

    // El servidor de mentira (127.0.0.1:9) rechaza la subida:
    // sincronizarSiPendiente debe intentarlo y fallar.
    await PerfilService.instance.sincronizarSiPendiente();

    final fila = await _esperarEvento('perfil_sync_fallo');
    expect(fila, isNotNull,
        reason: 'el fallo de la pierna de perfil ya no se traga: '
            'debe quedar en la bitácora (AppLog perfil/perfil_sync_fallo)');
    expect(fila!['modulo'], 'perfil');
    expect(fila['nivel'], 'error');
    // La semántica no cambia: sigue pendiente para el reintento.
    expect(prefs.getBool('perfil_sucio_gabriel'), isTrue);
  });
}
