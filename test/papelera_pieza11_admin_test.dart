/// 1.40 · Papelera, pieza 11 (contador en Administración):
///
/// La tarjeta «Papelera» del módulo «Clientes e invitados»
/// enseña una insignia con el conteo de clientes inactivos
/// del espejo local (patrón de los vales de Premios):
/// - con inactivos en el espejo, la insignia muestra el
///   conteo y el resumen lo dice;
/// - con cero inactivos, NO se pinta insignia (regla de la
///   casa: los contadores en cero no aparecen).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/admin.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtFalso(String email, {int? telegramId}) {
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
    'app_metadata': {
      if (telegramId != null) 'telegram_id': telegramId,
      'provider': 'email',
    },
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesion(WidgetTester tester, {int? telegramId}) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso('jc@ironbody.local', telegramId: telegramId),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000dd',
      'aud': 'authenticated',
      'email': 'jc@ironbody.local',
      'app_metadata': {
        if (telegramId != null) 'telegram_id': telegramId,
        'provider': 'email',
      },
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });
}

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  try {
    await File(p.join(dir, 'ironbody.db')).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<bool> _esperarHasta(WidgetTester tester, Finder f,
    {int intentos = 60}) async {
  for (var i = 0; i < intentos; i++) {
    if (f.evaluate().isNotEmpty) return true;
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  return f.evaluate().isNotEmpty;
}

Future<void> _ciclos(WidgetTester tester, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void _mockAppLinks() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockStreamHandler(
          const EventChannel('com.llfbandit.app_links/events'),
          MockStreamHandler.inline(onListen: (args, events) {}));
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.app_links/messages'),
          (call) async => null);
}

Future<void> _sembrarInactivo(int id, String nombre) {
  return LocalDb.instance.upsertMirror('clientes', id, {
    'id': id,
    'nombre': nombre,
    'estado': 'inactivo',
    'carnet': '90010100$id',
    'telefono': '581100$id',
    'pagado_hasta': '2026-10-01',
  }, 1);
}

/// Abre el Panel, entra al módulo «Clientes e invitados» y
/// deja la tarjeta «Papelera» visible.
Future<void> _abrirTarjetaPapelera(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(home: AdminScreen()));
  expect(await _esperarHasta(tester, find.text('ESTACIÓN DIARIA')),
      isTrue,
      reason: 'el Panel no terminó de cargar');
  await tester.scrollUntilVisible(find.text('Clientes e invitados'), 300,
      maxScrolls: 80);
  await tester.pump();
  await tester.tap(find.text('Clientes e invitados'));
  await _ciclos(tester);
  await tester.scrollUntilVisible(find.text('Papelera'), 300,
      maxScrolls: 60);
  await tester.pump();
  expect(find.text('Papelera'), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    _mockAppLinks();
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
  });

  testWidgets(
      'pieza 11 · con inactivos en el espejo, la tarjeta de '
      'Papelera enseña la insignia con el conteo', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await _bdVacia();
      await _sembrarInactivo(811, 'Inactivo Uno Pieza11');
      await _sembrarInactivo(812, 'Inactivo Dos Pieza11');
    });
    await _fijarSesion(tester, telegramId: 735772141);
    expect(AuthService().isOwner, isTrue);
    await _abrirTarjetaPapelera(tester);

    const claveInsignia = ValueKey('insignia-conteo-tarjeta');
    expect(
        await _esperarHasta(tester, find.byKey(claveInsignia)),
        isTrue,
        reason: 'la insignia del conteo de Papelera no apareció');
    // La insignia vive en la tarjeta de Papelera y dice «2».
    final tarjeta = find.ancestor(
        of: find.text('Papelera'), matching: find.byType(Tarjeta));
    expect(
        find.descendant(of: tarjeta, matching: find.byKey(claveInsignia)),
        findsOneWidget);
    expect(find.descendant(of: tarjeta, matching: find.text('2')),
        findsOneWidget);
    expect(find.text('2 inactivos en la papelera'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'pieza 11 · con cero inactivos, la tarjeta de Papelera '
      'NO pinta insignia', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(_bdVacia);
    await _fijarSesion(tester, telegramId: 735772141);
    expect(AuthService().isOwner, isTrue);
    await _abrirTarjetaPapelera(tester);
    await _ciclos(tester, 8);

    expect(find.byKey(const ValueKey('insignia-conteo-tarjeta')),
        findsNothing,
        reason: 'con cero inactivos la insignia no debe pintarse');
    expect(find.text('Inactivos y papelera'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
