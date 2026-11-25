/// 1.39 (Yunque Y-03) — cazador: la notificación de ops
/// sin subir dice el plural REAL según la cantidad.
///
/// En la base el texto era «Quedaron N operación(es) sin
/// subir…»: con N=1 el verbo quedaba en plural y el
/// «(es)» se veía en la notificación nativa.
///
/// Arnés: el de jornada (sesión real inyectada) + canal
/// de recordatorios capturado.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/aviso_pendientes.dart';
import 'package:ironbody_gym/localdb.dart';

import 'jornada_ayudas.dart';

const _uidDueno = '00000000-0000-0000-0000-0000000000e6';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(jornadaSetUpAll);

  final textosProgramados = <String>[];

  setUp(() {
    textosProgramados.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('ironbody/recordatorios'),
            (call) async {
      if (call.method == 'programar') {
        final args = call.arguments as Map<dynamic, dynamic>;
        textosProgramados.add('${args['texto']}');
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('ironbody/recordatorios'), null);
  });

  Future<void> sembrarPendientesYMostrar(
      WidgetTester tester, int n) async {
    await tester.runAsync(() async {
      final db = await LocalDb.instance.db;
      for (var i = 0; i < n; i++) {
        await db.insert('ops_queue', {
          'op_uuid': 'y03-op-$n-$i',
          'tipo': 'pago_mensual',
          'payload': jsonEncode({'i': i}),
          'estado': 'pendiente',
          'creada_ts': '2026-11-25T08:00:00.000',
        });
      }
      await AvisoPendientesSync.dejarMarca(n, userId: _uidDueno);
      await AvisoPendientesSync.mostrarSiPendiente();
    });
  }

  testWidgets('Y-03 · con 1 pendiente: «Quedó 1 operación '
      'sin subir»', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    expect(AuthService().userId, _uidDueno);
    await sembrarPendientesYMostrar(tester, 1);
    expect(textosProgramados, hasLength(1),
        reason: 'la notificación se programó una vez');
    expect(textosProgramados.single,
        contains('Quedó 1 operación sin subir'),
        reason: 'singular real: verbo y nombre en singular');
    expect(textosProgramados.single, isNot(contains('(es)')),
        reason: 'fuera el plural perezoso');
    expect(textosProgramados.single, isNot(contains('Quedaron')),
        reason: 'con 1 no vale el verbo en plural');
  });

  testWidgets('Y-03 · con 3 pendientes: «Quedaron 3 '
      'operaciones sin subir»', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await sembrarPendientesYMostrar(tester, 3);
    expect(textosProgramados, hasLength(1));
    expect(textosProgramados.single,
        contains('Quedaron 3 operaciones sin subir'),
        reason: 'plural real con su cantidad');
    expect(textosProgramados.single, isNot(contains('(es)')));
  });
}
