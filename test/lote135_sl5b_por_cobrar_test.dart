/// LOTE 1.35 · SL-5B — G04-12: el héroe «Dinero en la
/// calle» de PorCobrar se asienta con MontoAnimado (la
/// pieza de la casa), no con un Text crudo que salta
/// de «…» a la cifra.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/por_cobrar.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtFalso(String email, int telegramId) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000ee',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesion(String email, int telegramId) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso(email, telegramId),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000ee',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
  });

  testWidgets('G04-12 · la cifra del héroe es un MontoAnimado',
      (tester) async {
    await tester.runAsync(() async {
      await _fijarSesion('jctr0602@ironbody.gym', 735772141);
      // 1.38 (DES-NE-03): el héroe solo se pinta CON dinero
      // en la calle — la prueba siembra un fiado real para
      // seguir afirmando lo suyo (la cifra animada) sobre
      // el estado en que el héroe existe.
      await LocalDb.instance.upsertMirror('clientes', 30, {
        'id': 30,
        'nombre': 'Fiado Héroe',
        'estado': 'activo',
      }, 1);
      await LocalDb.instance.upsertMirror('suplementos', 5, {
        'id': 5,
        'nombre': 'Whey Héroe',
        'stock': 10,
        'precio': 5000,
        'moneda': 'CUP',
      }, 1);
      await LocalDb.instance.upsertMirror('ventas_suplementos', 77, {
        'id': 77,
        'suplemento_id': 5,
        'cantidad': 1,
        'precio': 5000,
        'moneda': 'CUP',
        'fecha': '2026-11-20',
        'es_fiado': 1,
        'fiado_cliente_id': 30,
        'comprador_nombre': 'Fiado Héroe',
        'registrado_por': 735772141,
      }, 2);
      await tester.pumpWidget(
          const MaterialApp(home: PorCobrarScreen()));
    });
    await tester.runAsync(() async {
      for (var i = 0; i < 8; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        await tester.pump(const Duration(milliseconds: 16));
      }
    });
    final heroe = find.ancestor(
      // F2G-25 (128-06): un solo nombre para el concepto —
      // el héroe se llama como la pantalla: «Por cobrar»
      // (antes «Dinero en la calle»).
      of: find.text('Por cobrar'),
      matching: find.byType(Tarjeta),
    );
    expect(heroe, findsOneWidget, reason: 'el héroe se pintó');
    expect(
      find.descendant(of: heroe, matching: find.byType(MontoAnimado)),
      findsOneWidget,
      reason: 'la cifra combinada se asienta animada, no salta',
    );
  });
}
