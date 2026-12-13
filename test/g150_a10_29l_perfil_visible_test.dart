/// A10-29·l (Gestión 1.50) — la vista «Así lo ven los
/// clientes» de un perfil de Comunidad honra el flag
/// `visible` de la respuesta: si el cliente no comparte
/// su perfil, la pantalla lo dice y NO pinta los bloques
/// compartidos como si fueran públicos. Con visible, el
/// comportamiento es el de siempre.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/panel_comunidad.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtDeMentira(String email) {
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

Future<void> _fijarSesion(WidgetTester tester) async {
  final sesion = jsonEncode({
    'access_token': _jwtDeMentira('jctr0602@ironbody.gym'),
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

Future<void> _abrirVerPerfil(WidgetTester tester,
    {required bool visible}) async {
  await _fijarSesion(tester);
  await tester.pumpWidget(MaterialApp(
    home: ComunidadPanelScreen(
      cargarPerfiles: () async => const {
        'ok': true,
        'total_clientes': 179,
        'reportes_pendientes_ids': <int>[],
        'perfiles': [
          {
            'cliente_id': 5,
            'nombre': 'Ana',
            'visible': true,
            'oculto_admin': false,
            'mostrar_marcas': true,
            'mostrar_actividad': false,
            'mostrar_rutina': false,
            'mostrar_constancia': false,
          },
        ],
      },
      ocultarPerfil: (id, ocultar) async => const {'ok': true},
      verPerfil: (id) async => {
        'ok': true,
        'visible': visible,
        'oculto_admin': false,
        'perfil': {
          'cliente_id': 5,
          'identidad': 'Ana',
          'marcas': {
            'lista': [1, 2],
          },
        },
        'apagados': <String>[],
      },
    ),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Ver perfil'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (args, events) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.llfbandit.app_links/messages'),
            (call) async => null);
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  testWidgets('A10-29·l · perfil NO visible: se dice y no se pintan '
      'los bloques como públicos', (tester) async {
    await _abrirVerPerfil(tester, visible: false);
    expect(find.textContaining('No visible en el directorio'),
        findsOneWidget);
    expect(find.text('LO QUE COMPARTE'), findsNothing);
    expect(find.textContaining('marcas publicadas'), findsNothing);
  });

  testWidgets('A10-29·l · perfil visible: los bloques se pintan '
      'como siempre', (tester) async {
    await _abrirVerPerfil(tester, visible: true);
    expect(find.textContaining('No visible en el directorio'),
        findsNothing);
    expect(find.text('LO QUE COMPARTE'), findsOneWidget);
    expect(find.textContaining('2 marcas publicadas'), findsOneWidget);
  });
}
