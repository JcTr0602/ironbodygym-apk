/// YUNQUE 1.42 → 1.43 · B-08: la tarjeta de cierre de la
/// bandeja se muestra si hoy hubo decisiones (confirmadas
/// O rechazadas), pero su única cifra era
/// `_totalConfirmadoHoy`: con solo rechazos pintaba
/// «Confirmado hoy: 0 CUP» — una fila de dinero en cero,
/// la clase que las reglas de la casa mandan no pintar.
///
/// Corrección: la línea de confirmado solo se pinta si
/// suma > 0, y los rechazos del día se rotulan como lo
/// que son («N reporte(s) rechazado(s) hoy»), sin cifra
/// de dinero inventada.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/ui/reportes_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Map<String, dynamic> _fila({
  required int id,
  required String nombre,
  required int monto,
  required String estado,
}) {
  return {
    'id': id,
    'invitado_id': 'inv-$id',
    'nombre': nombre,
    'telefono': '58190000',
    'monto_cup': monto,
    'referencia': 'REF$id',
    'banco': 'BANDEC',
    'meses': 1,
    'dias': 30,
    'estado': estado,
    // La RPC devuelve instantes UTC verdaderos y
    // instanteServidorHabana los pasa a pared habanera con
    // aHabana: la fila lleva el instante real de ahora en
    // UTC (ojo: ahoraHabana() es pared con disfraz UTC —
    // convertir ESO a UTC manda la fila al día anterior,
    // el tropiezo que escondía este escenario).
    'creado_en': DateTime.now().toUtc().toIso8601String(),
  };
}

PlusReportesService _svc({
  List<Map<String, dynamic>> confirmados = const [],
  List<Map<String, dynamic>> rechazados = const [],
}) =>
    PlusReportesService(rpc: (nombre, params) async {
      return switch (params?['p_estado']) {
        'confirmado' => confirmados,
        'rechazado' => rechazados,
        'vencido' => const [],
        _ => const [],
      };
    });

Future<bool> _esperarTexto(WidgetTester tester, String texto,
    {int intentos = 16}) async {
  for (var i = 0; i < intentos; i++) {
    if (find.textContaining(texto).evaluate().isNotEmpty) return true;
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  return find.textContaining(texto).evaluate().isNotEmpty;
}

Future<void> _abrir(WidgetTester tester, PlusReportesService svc) async {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: ReportesPlusScreen(
      servicio: svc,
      esDueno: true,
      cargarConvertidos: () async => const {},
      cargarPrecioBasePlus: () async => 1000,
    ),
  ));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
  });

  setUp(() async {
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  testWidgets('B-08: solo rechazos hoy → la tarjeta de cierre '
      'NO pinta «Confirmado hoy: 0 CUP» y rotula el rechazo',
      (tester) async {
    await _abrir(
        tester,
        _svc(rechazados: [
          _fila(id: 9, nombre: 'Rita', monto: 1000, estado: 'rechazado'),
        ]));
    expect(await _esperarTexto(tester, 'Bandeja limpia ✓'), isTrue);
    expect(find.textContaining('Confirmado hoy'), findsNothing,
        reason: 'ninguna cifra de dinero en cero se pinta');
    expect(find.textContaining('rechazado hoy'), findsOneWidget,
        reason: 'el rechazo del día se dice como lo que es');
    expect(tester.takeException(), isNull);
  });

  testWidgets('B-08: confirmado y rechazado hoy → ambas '
      'líneas, cada una con su verdad', (tester) async {
    await _abrir(
        tester,
        _svc(
          confirmados: [
            _fila(id: 8, nombre: 'Coco', monto: 1000, estado: 'confirmado'),
          ],
          rechazados: [
            _fila(id: 9, nombre: 'Rita', monto: 1000, estado: 'rechazado'),
          ],
        ));
    expect(await _esperarTexto(tester, 'Bandeja limpia ✓'), isTrue);
    expect(find.text('Confirmado hoy: 1.000 CUP'), findsOneWidget);
    expect(find.textContaining('rechazado hoy'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
