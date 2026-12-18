// 1.52 · FLUIDEZ a3 (auditoría de fluidez/UX, hallazgo 5) —
// Cuentas por cobrar va por ListView.builder: con 60 vencidos
// sembrados, la primera pintura construye SOLO las filas que
// caben (no las 60 tarjetas de golpe) y la última fila se
// alcanza desplazando (nace al pedirla el builder).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/buscar.dart' show FilaCliente;
import 'package:ironbody_gym/ui/cuentas_cobrar.dart';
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
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
  });

  testWidgets('a3: las tarjetas de vencidos nacen por demanda',
      (tester) async {
    await tester.runAsync(() async {
      await _fijarSesion('jctr0602@ironbody.gym', 735772141);
      // 60 vencidos de hace 10 días (banda «De 1 a 30 días»).
      final hace10 = DateTime.now()
          .subtract(const Duration(days: 10))
          .toIso8601String()
          .substring(0, 10);
      for (var i = 1; i <= 60; i++) {
        await LocalDb.instance.upsertMirror('clientes', 1000 + i, {
          'id': 1000 + i,
          'nombre': 'Vencido $i',
          'estado': 'activo',
          'pagado_hasta': hace10,
        }, i);
      }
      await tester.pumpWidget(
          const MaterialApp(home: CuentasCobrarScreen()));
    });
    await tester.runAsync(() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        await tester.pump(const Duration(milliseconds: 16));
      }
    });
    // La cabecera del grupo cuenta los 60…
    expect(find.textContaining('De 1 a 30 días (60)'), findsOneWidget);
    // …pero las filas construidas son solo las visibles
    // (con children: serían las 60 de golpe).
    final filas = find.byType(FilaCliente).evaluate().length;
    expect(filas, greaterThan(0));
    expect(filas, lessThan(60),
        reason: 'ListView.builder no construye las 60 tarjetas');
    // La última fila no existe aún en el árbol…
    expect(find.text('Vencido 60'), findsNothing);
    // …y nace al desplazar hasta el final.
    await tester.fling(
        find.byType(ListView), const Offset(0, -400), 1000);
    await tester.pump();
    await tester.fling(
        find.byType(ListView), const Offset(0, -4000), 1000);
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.fling(
          find.byType(ListView), const Offset(0, -4000), 1000);
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Vencido 60'), findsOneWidget,
        reason: 'la última tarjeta se alcanza desplazando');
  });
}
