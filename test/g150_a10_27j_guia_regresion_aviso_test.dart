/// A10-27·j (Gestión 1.50) — el aviso «sin regresión» de
/// la sección Regresión del editor de la Guía reacciona al
/// teclear: antes se leía `_regresion.text` en build pero
/// ningún onChanged reconstruía, así que el aviso quedaba
/// congelado hasta que otra cosa repintara la pantalla.
/// Ahora va atado al controlador (ValueListenableBuilder).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/guia_editor.dart';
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

Future<void> _fijarSesionDueno(WidgetTester tester) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso('jc@ironbody.local', 735772141),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000dd',
      'aud': 'authenticated',
      'email': 'jc@ironbody.local',
      'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });
}

Future<void> _asentarHasta(
    WidgetTester tester, bool Function() condicion) async {
  for (var i = 0; i < 60 && !condicion(); i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pump();
}

Map<String, dynamic> _fichaSinRegresion() => {
      'id': 'press-banca-plano',
      'titulo': 'Press de banca plano',
      'sinonimos': ['press plano'],
      'equipoId': 'banca-plana',
      'musculosPrincipales': ['pecho'],
      'musculosSecundarios': ['tríceps'],
      'siluetaId': 'pecho',
      'esencial': true,
      'vistaRapida': {
        'ajusteMaquina': 'Banco plano',
        'claves': ['Escápulas juntas'],
        'advertenciaClave': 'No rebotar',
      },
      'dosificacion': {
        'series': 3,
        'repeticiones': '8-12',
        'descanso': '90 s',
        'pesoInicial': 'Barra sola',
      },
      'ejecutar': ['Acuéstate.'],
      'errores': ['Arquear.'],
      'seguridad': {
        'senalParada': 'Dolor',
        'autoVerificacion': 'Toca el pecho',
      },
      'regresion': '',
      'revision': 1,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_g150_a10_27j.db';

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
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
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'test_g150_a10_27j.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  testWidgets('A10-27·j · el aviso de regresión aparece y desaparece '
      'al teclear, sin otra repintura', (tester) async {
    await _fijarSesionDueno(tester);
    await tester.pumpWidget(MaterialApp(
      home: GuiaEditorScreen(publicado: _fichaSinRegresion()),
    ));
    await _asentarHasta(
        tester, () => find.text('Press de banca plano').evaluate().isNotEmpty);
    final campo = find.byWidgetPredicate((w) =>
        w is TextField &&
        w.decoration?.labelText == 'Regresión (si queda vacía, se avisa)');
    await tester.scrollUntilVisible(campo, 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump();
    expect(find.textContaining('Aviso: sin regresión'), findsOneWidget);
    await tester.enterText(campo, 'Flexiones');
    await tester.pump();
    expect(find.textContaining('Aviso: sin regresión'), findsNothing);
    await tester.enterText(campo, '');
    await tester.pump();
    expect(find.textContaining('Aviso: sin regresión'), findsOneWidget);
  });
}
