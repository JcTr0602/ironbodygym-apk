// ARGÓN M2-05 (MATIZADO: núcleo real) — incoherencias de
// la congelación en la ficha:
//  a) la aprobada mostrada era «la primera por creadoEn
//     DESC»: una programada recién creada tapaba la pausa
//     EN CURSO. Ahora manda el selector de G-A-61.
//  b) sobre una pausa MATERIALIZADA se ofrecía «Cerrar
//     ahora» y el diálogo prometía devolver días ya
//     aplicados. Ahora se enseña solo como información.
//  c) aprobadasDeCliente incluía las materializadas: la
//     vía legada de descongelar intentaba «cerrarlas».
//  d) el fallo de lectura pintaba «sin congelación»
//     (triestado propagado en deClienteTri/vigenteStaffTri;
//     aquí se caza el contrato del servicio).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/congelaciones_gestion.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/ficha_congelacion.dart';

import 'jornada_ayudas.dart';

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _fmt(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

Future<void> _drenar(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _sembrarDosAprobadas() async {
  final hoy = ahoraHabana();
  // A: EN CURSO, creada ANTES (la que el orden viejo tapaba).
  await LocalDb.instance.upsertMirror('cliente_congelaciones', 501, {
    'id': 'cg-en-curso',
    'cliente_id': 77,
    'motivo_categoria': 'viaje',
    'motivo': 'Viaje',
    'estado': 'aprobada',
    'desde': _iso(hoy.subtract(const Duration(days: 2))),
    'hasta': _iso(hoy.add(const Duration(days: 8))),
    'inicio_efectivo': _iso(hoy.subtract(const Duration(days: 2))),
    'hasta_efectivo': _iso(hoy.add(const Duration(days: 8))),
    'creado_en': '2026-11-01T10:00:00',
  }, 1);
  // B: PROGRAMADA, creada DESPUÉS (ganaba por creadoEn DESC).
  await LocalDb.instance.upsertMirror('cliente_congelaciones', 502, {
    'id': 'cg-programada',
    'cliente_id': 77,
    'motivo_categoria': 'trabajo',
    'motivo': 'Trabajo',
    'estado': 'aprobada',
    'desde': _iso(hoy.add(const Duration(days: 10))),
    'hasta': _iso(hoy.add(const Duration(days: 20))),
    'inicio_efectivo': _iso(hoy.add(const Duration(days: 10))),
    'hasta_efectivo': _iso(hoy.add(const Duration(days: 20))),
    'creado_en': '2026-11-20T10:00:00',
  }, 2);
}

Future<void> _sembrarMaterializada() async {
  final hoy = ahoraHabana();
  await LocalDb.instance.upsertMirror('cliente_congelaciones', 503, {
    'id': 'cg-materializada',
    'cliente_id': 78,
    'motivo_categoria': 'otro',
    'motivo': 'Ya aplicada',
    'estado': 'aprobada',
    'desde': _iso(hoy.subtract(const Duration(days: 20))),
    'hasta': _iso(hoy.subtract(const Duration(days: 10))),
    'inicio_efectivo': _iso(hoy.subtract(const Duration(days: 20))),
    'hasta_efectivo': _iso(hoy.subtract(const Duration(days: 10))),
    'dias_materializados': 6,
    'creado_en': '2026-11-01T10:00:00',
  }, 3);
}

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'M2-05a · con una en curso y una programada, la '
      'sección enseña la EN CURSO (selector G-A-61)',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _sembrarDosAprobadas();
    jornadaViewport(tester);
    final hoy = ahoraHabana();

    await tester.pumpWidget(MaterialApp(
      theme: AppTema.claro(),
      home: const Scaffold(
        body: SingleChildScrollView(
          child: SeccionCongelacionFicha(clienteId: 77),
        ),
      ),
    ));
    await _drenar(tester);

    expect(find.textContaining('En curso'), findsWidgets,
        reason: 'la pausa que corre manda sobre la '
            'programada recién creada');
    expect(
        find.textContaining(
            _fmt(hoy.subtract(const Duration(days: 2)))),
        findsWidgets,
        reason: 'la ventana pintada es la de la pausa en curso');
    expect(find.text('Cerrar ahora'), findsOneWidget,
        reason: 'la pausa en curso sí se puede cerrar');
  });

  testWidgets(
      'M2-05b · pausa materializada: información sin '
      '«Cerrar ahora» ni promesas', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _sembrarMaterializada();
    jornadaViewport(tester);

    await tester.pumpWidget(MaterialApp(
      theme: AppTema.claro(),
      home: const Scaffold(
        body: SingleChildScrollView(
          child: SeccionCongelacionFicha(clienteId: 78),
        ),
      ),
    ));
    await _drenar(tester);

    expect(find.text('Cerrar ahora'), findsNothing,
        reason: 'una pausa con los días ya aplicados no '
            'se ofrece para cerrar');
    expect(find.textContaining('días ya aplicados'), findsWidgets);
  });

  testWidgets(
      'M2-05c · el servicio: aprobadasDeCliente excluye '
      'las materializadas y deClienteTri propaga el ok',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _sembrarDosAprobadas();
    await _sembrarMaterializada();

    final aprobadas = await tester.runAsync(() =>
        CongelacionesService.instance.aprobadasDeCliente(78));
    expect(aprobadas!.ok, isTrue);
    expect(aprobadas.datos, isEmpty,
        reason: 'la única aprobada del 78 está '
            'materializada: nada que cerrar');

    final tri = await tester.runAsync(
        () => CongelacionesService.instance.deClienteTri(77));
    expect(tri!.ok, isTrue);
    expect(tri.datos, hasLength(2));
  });
}
