/// Arnés compartido de los tests dirigidos ANUNCIOS
/// (P-02 en adelante): sesión de dueño de mentira sobre
/// Supabase local, como lote135_sl10_anuncios_test.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String jwtDeMentiraAnuncios(String email) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000aa',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> fijarSesionDuenoAnuncios(WidgetTester tester) async {
  final sesion = jsonEncode({
    'access_token': jwtDeMentiraAnuncios('jctr0602@ironbody.gym'),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000aa',
      'aud': 'authenticated',
      'email': 'jctr0602@ironbody.gym',
      'app_metadata': {'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });
}

Future<void> asentarHastaAnuncios(
    WidgetTester tester, bool Function() condicion) async {
  for (var i = 0; i < 60 && !condicion(); i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pump();
}

/// Inicializa Supabase una sola vez por archivo de test
/// (llamar en setUpAll).
Future<void> prepararSupabaseAnuncios() async {
  SharedPreferences.setMockInitialValues({});
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockStreamHandler(
          const EventChannel('com.llfbandit.app_links/events'),
          MockStreamHandler.inline(onListen: (args, events) {}));
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.app_links/messages'),
          (call) async => null);
  await Supabase.initialize(url: 'http://127.0.0.1:9', publishableKey: 'dummy');
}

/// Una fila de anuncio en el formato de admin_anuncios_listar.
Map<String, dynamic> filaAnuncio({
  int id = 9,
  String? titulo = 'Aviso de prueba',
  String cuerpo = 'Texto del aviso.',
  String audiencia = 'todos',
  List<int> clienteIds = const [],
  bool descartable = true,
  String? desde,
  String? hasta,
  bool activo = true,
  String versionModo = 'todas',
  String? version,
  Map<String, dynamic> extra = const {},
}) =>
    {
      'id': id,
      'titulo': titulo,
      'cuerpo_md': cuerpo,
      'audiencia': audiencia,
      'cliente_ids': clienteIds,
      'descartable': descartable,
      'desde': desde,
      'hasta': hasta,
      'activo': activo,
      'creado_en': '2026-11-06T10:00:00Z',
      'actualizado_en': '2026-11-06T10:00:00Z',
      'audiencia_version_modo': versionModo,
      'audiencia_version': version,
      ...extra,
    };
