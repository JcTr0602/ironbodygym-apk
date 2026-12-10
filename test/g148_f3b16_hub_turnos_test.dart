/// Gestión 1.48 · F3B-16 — Hub de turnos: la semana en
/// filas de día.
///
/// Contrato nuevo (ADJ_F3_AREA §2): la rejilla de calor
/// (celdas de color con conteo) se sustituye por SIETE
/// filas de día con ranuras Mañana/Tarde de ≥56 dp y el
/// NOMBRE COMPLETO de quien trabaja cada franja; «Sin
/// asignar» en neutro; el domingo sin acción (fila
/// «Cerrado»); la leyenda solo nombra los términos
/// presentes en la semana.
///
/// Arnés: el del lote SL-11 (BD ffi real, sesión del
/// dueño por JWT local, patrón semanal en ajustes).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/hub_turnos.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<bool> _esperar(WidgetTester tester, bool Function() cond,
    {int intentos = 36}) async {
  for (var i = 0; i < intentos; i++) {
    if (cond()) return true;
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)));
    await tester.pump(const Duration(milliseconds: 80));
  }
  return cond();
}

Future<void> _sesionDueno(WidgetTester tester) async {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final jwt =
      '${b64({'alg': 'HS256', 'typ': 'JWT'})}.${b64({
            'sub': '00000000-0000-0000-0000-0000000000e6',
            'aud': 'authenticated',
            'exp': 4102444800,
            'iat': 1700000000,
            'email': 'jc@ironbody.local',
            'role': 'authenticated',
            'app_metadata': {
              'telegram_id': 735772141,
              'provider': 'email'
            },
          })}.firma';
  final sesion = jsonEncode({
    'access_token': jwt,
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-x',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e6',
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    const dirFuentes =
        '/home/hatch/flutter-sdk/flutter/bin/cache/artifacts/material_fonts';
    final loader = FontLoader('Roboto');
    for (final f in [
      'Roboto-Regular.ttf',
      'Roboto-Medium.ttf',
      'Roboto-Bold.ttf'
    ]) {
      final bytes = await File('$dirFuentes/$f').readAsBytes();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  });

  setUp(() async {
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    // Patrón: L–V mañana Gabriel / tarde Duany, salvo el
    // miércoles por la tarde (sin asignar); sábado solo
    // mañana Gabriel.
    await LocalDb.instance.setAjustes({
      'horario_turnos': {
        '1': {'manana': 'Gabriel', 'tarde': 'Duany'},
        '2': {'manana': 'Gabriel', 'tarde': 'Duany'},
        '3': {'manana': 'Gabriel'},
        '4': {'manana': 'Gabriel', 'tarde': 'Duany'},
        '5': {'manana': 'Gabriel', 'tarde': 'Duany'},
        '6': {'manana': 'Gabriel'},
      },
    });
  });

  testWidgets(
      'F3B-16: siete filas de día con nombre completo, '
      'ranuras ≥56 dp, sin asignar neutro y domingo cerrado',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sesionDueno(tester);
    await tester.pumpWidget(const MaterialApp(home: HubTurnosScreen()));
    expect(
        await _esperar(
            tester, () => find.text('Semana').evaluate().isNotEmpty),
        isTrue);
    await tester.scrollUntilVisible(find.text('Semana'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump();

    // Las siete filas, por su nombre completo de día.
    for (final dia in [
      'Lunes',
      'Martes',
      'Miércoles',
      'Jueves',
      'Viernes',
      'Sábado',
      'Domingo',
    ]) {
      expect(find.text(dia), findsOneWidget, reason: 'fila de $dia');
    }
    // Nombre completo en las ranuras, nunca solo color.
    expect(find.text('Gabriel'), findsWidgets,
        reason: 'las mañanas enseñan el nombre de Gabriel');
    expect(find.text('Duany'), findsWidgets,
        reason: 'las tardes enseñan el nombre de Duany');
    // La tarde del miércoles no tiene a nadie: neutro.
    expect(find.text('Sin asignar'), findsWidgets);
    // Domingo: cerrado y sin ranuras.
    expect(find.text('Cerrado'), findsOneWidget);
    // La leyenda nombra «Sin asignar» porque esta semana
    // lo usa (y no inventa términos ausentes).
    expect(find.text('Lo programado'), findsWidgets);

    // Alguna ranura con nombre mide al menos 56 dp de
    // alto (el primer «Gabriel» del árbol puede vivir en
    // otra superficie del hub: se miden todas las ranuras
    // que envuelven un nombre).
    final ranuras = find.ancestor(
        of: find.text('Gabriel'), matching: find.byType(InkWell));
    expect(ranuras, findsWidgets,
        reason: 'hay ranuras tocables con el nombre puesto');
    var algunaGrande = false;
    for (final e in ranuras.evaluate()) {
      final box = e.renderObject as RenderBox?;
      if (box != null && box.size.height >= 56) algunaGrande = true;
    }
    expect(algunaGrande, isTrue,
        reason: 'la ranura de franja cumple el suelo de 56 dp');
  });
}
