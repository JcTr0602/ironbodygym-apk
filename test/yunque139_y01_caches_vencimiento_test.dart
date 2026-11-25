/// 1.39 (Yunque Y-01) — cazador: al VENCER la sesión
/// (retirarSesionLocal, la salida de todos los caminos de
/// vencimiento) se purgan las cachés de fotos, igual que
/// en el cierre deliberado (signOut, G12-05/G4).
///
/// En la base, retirarSesionLocal solo limpiaba
/// AccesoAppCache: las fotos ya vistas de clientes
/// (incluidas las de protegidos) quedaban en disco para
/// el siguiente usuario del teléfono, contra la regla
/// que el propio signOut declara.
///
/// La BD y las ops sin subir NO se tocan en esta ruta
/// (eso es lo que retirarSesionLocal protege); aquí se
/// verifica solo la purga de las dos cachés.
///
/// Arnés: servidor falso local para gotrue (token +
/// logout), como el de opt_sync_g1 — Supabase se
/// inicializa directo contra él.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/fotos.dart';
import 'package:ironbody_gym/fotos_progreso_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// PNG transparente de 1×1 (el mismo del arnés G4).
final _png1px = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

String _jwtConExp(int exp, String email) {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  return '${b64('{"alg":"HS256","typ":"JWT"}')}'
      '.${b64('{"exp":$exp,"sub":"uuid-$email",'
          '"email":"$email","aud":"authenticated"}')}'
      '.firma';
}

String _nombreVigente(String storagePath) {
  final san = storagePath.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
  final p = storagePath.toLowerCase();
  final ext = p.endsWith('.webp')
      ? '.webp'
      : p.endsWith('.png')
          ? '.png'
          : '.jpg';
  return '$san$ext';
}

Future<HttpServer> _servidorAuthFalso() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      final cuerpo = await utf8.decoder.bind(req).join();
      res.headers.contentType = ContentType.json;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final email =
            (jsonDecode(cuerpo) as Map)['email'] as String? ?? '';
        final exp =
            (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
        res.write(jsonEncode({
          'access_token': _jwtConExp(exp, email),
          'token_type': 'bearer',
          'expires_in': 3600,
          'refresh_token': 'refresh-falso',
          'user': {
            'id': 'uuid-$email',
            'email': email,
            'aud': 'authenticated',
            'app_metadata': {'provider': 'email', 'rol': 'admin'},
            'user_metadata': <String, dynamic>{},
          },
        }));
      } else if (path.endsWith('/auth/v1/logout')) {
        res.statusCode = 204;
      } else if (req.method == 'GET') {
        res.write('[]');
      } else {
        res.statusCode = 201;
        res.write('[]');
      }
    } finally {
      await res.close();
    }
  });
  return server;
}

/// El binding de test sustituye el HttpClient por uno
/// que responde 400 a todo; este override devuelve el
/// cliente REAL (el truco del arnés de opt_sync_g1) para
/// que gotrue hable con el servidor falso local.
class _HttpReal extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    HttpOverrides.global = null;
    try {
      return HttpClient(context: context);
    } finally {
      HttpOverrides.global = this;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;
  late Directory docs;
  late Directory baseProgreso;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    HttpOverrides.global = _HttpReal();
    server = await _servidorAuthFalso();
    await Supabase.initialize(
        url: 'http://127.0.0.1:${server.port}',
        publishableKey: 'dummy');
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'jctr0602@ironbody.gym',
      password: 'falso',
    );
  });

  tearDownAll(() async {
    HttpOverrides.global = null;
    await server.close(force: true);
  });

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('y01_docs');
    baseProgreso = await Directory.systemTemp.createTemp('y01_prog');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    FotosProgresoCache.instance.dirBasePruebas = baseProgreso;
  });

  tearDown(() async {
    FotosProgresoCache.instance.dirBasePruebas = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null);
    for (final d in [docs, baseProgreso]) {
      try {
        await d.delete(recursive: true);
      } catch (_) {}
    }
  });

  test(
      'Y-01 · el vencimiento purga FotoCache y '
      'FotosProgresoCache (como el cierre deliberado)',
      () async {
    expect(AuthService().session, isNotNull,
        reason: 'control: hay sesión viva del dueño');

    const ruta = 'clientes/910/uuid-y01_display.webp';
    final archivoFoto =
        File('${docs.path}/fotos_cache/${_nombreVigente(ruta)}');
    final archivoProgreso = File(
        '${baseProgreso.path}/fotos_progreso_cache/910/foto-y01');

    // Sembrar ambas cachés como quedarían tras abrir
    // fichas de clientes en la sesión del dueño.
    await archivoFoto.parent.create(recursive: true);
    await archivoFoto.writeAsBytes(List<int>.filled(1024, 7),
        flush: true);
    expect(await FotoCache.instance.enCache(ruta), isNotNull,
        reason: 'control: la foto de la ficha está en caché');
    final gen = FotosProgresoCache.instance.capturarGeneracion(910);
    await FotosProgresoCache.instance
        .guardarSiVigente(910, 'foto-y01', _png1px, gen);
    expect(await archivoProgreso.exists(), isTrue,
        reason: 'control: la foto de progreso está en disco');

    // La sesión VENCE (no hay cierre deliberado).
    await AuthService().retirarSesionLocal();

    expect(AuthService().session, isNull,
        reason: 'la sesión local quedó retirada');
    expect(await archivoFoto.exists(), isFalse,
        reason: 'la foto de la ficha no queda en disco '
            'para el siguiente usuario del teléfono');
    expect(await FotoCache.instance.enCache(ruta), isNull);
    expect(await archivoProgreso.exists(), isFalse,
        reason: 'la foto de progreso tampoco queda');
    expect(await FotosProgresoCache.instance.leer(910, 'foto-y01'),
        isNull);
  });
}
