/// A10-29·k (Gestión 1.50) — tras un retiro FALLIDO de
/// una rutina del gym, el botón principal no puede quedar
/// en «Retirando…»: el caso noRetirado suelta también la
/// marca _retirando (como ya hacía el guardado gemelo) y
/// el formulario queda listo para reintentar.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/editor_rutinas_gym.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtFalso(String email, int telegramId) {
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
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _sesionDueno(WidgetTester tester) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso('jc@ironbody.local', 735772141),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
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

Future<void> _pumps(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

const _press = FichaCatalogo(
  id: 'banco-plano_press-banca-plano',
  titulo: 'Press banca plano',
  slug: 'press-banca-plano',
  equipoNombre: 'Banco plano',
  musculos: ['Pectoral mayor'],
  grupo: 'pecho',
  descansoSeg: 120,
);
const _catalogo = [_press];

RutinaGymAdmin _rutina() => RutinaGymAdmin(
      id: 7,
      nombre: 'Día A',
      fichaIds: [_press.id],
      ejercicios: [
        EjercicioGymAdmin(fichaId: _press.id, series: const [
          SerieGymAdmin(repsMin: 10),
        ]),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => cargarCatalogoRutinasParaTest = null);

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
  });

  testWidgets('A10-29·k · retiro fallido: «Retirando…» no queda pegado',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      final dir = await getDatabasesPath();
      try {
        await File(p.join(dir, 'ironbody.db')).delete();
      } catch (_) {}
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
    });
    await _sesionDueno(tester);
    cargarCatalogoRutinasParaTest = () async => _catalogo;
    final servidor = [_rutina()];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (ctx) => Center(
                        child: ElevatedButton(
                      onPressed: () => Navigator.push(
                          ctx,
                          MaterialPageRoute<void>(
                              builder: (_) => FormularioRutinaScreen(
                                  rutina: _rutina(),
                                  retirarRutinaRpc: (id) async =>
                                      throw StateError('500'),
                                  listarRutinasRpc: () async =>
                                      List.of(servidor)))),
                      child: const Text('Abrir rutina'),
                    ))))));
    await tester.tap(find.text('Abrir rutina'));
    await _pumps(tester, 10);
    final boton = find.text('Retirar rutina');
    await tester.ensureVisible(boton);
    await _pumps(tester, 4);
    await tester.tap(boton);
    await _pumps(tester, 10);
    await tester.tap(find.text('Retirar'));
    await _pumps(tester, 20);
    expect(
        find.text('No se pudo retirar la rutina. Revisa la '
            'conexión e inténtalo de nuevo.'),
        findsOneWidget);
    // La marca de «retirando» se soltó: el botón principal
    // vuelve a su texto de guardar y está habilitado.
    expect(find.text('Retirando…'), findsNothing);
    expect(find.textContaining('Guardar cambios'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });
}
