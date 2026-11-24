// ARGÓN M2-08 (CONFIRMADO CON PRECISIONES) — si la
// cadena de carga local de la ficha lanzaba (BD bloqueada
// o corrupta), _cargaLocalTerminada nunca se levantaba y
// la ficha se quedaba en el esqueleto para siempre; y si
// la lectura de mediciones fallaba, la ficha pasaba []
// como dato inicial y la tarjeta afirmaba «Sin medidas»
// sin saberlo.
//
// Cazador 1: con la tabla de pagos caída, la ficha pinta
// EstadoError con «Reintentar» (ni esqueleto eterno ni
// «no encontrado»).
// Cazador 2: con la tabla de mediciones caída, la ficha
// abre (fallo tolerado) y la tarjeta de medidas —que
// recibe null y carga por sí misma— enseña SU error, no
// el vacío falso «Sin medidas registradas todavía.».
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/medidas_cliente.dart';
import 'package:ironbody_gym/ui/skeleton.dart';

import 'jornada_ayudas.dart';

Future<void> _drenar(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _quemarTimers(WidgetTester tester) async {
  await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 3)));
  await tester.pump();
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

Future<void> _sembrarCliente(WidgetTester tester, int id) async {
  await tester.runAsync(() async {
    await LocalDb.instance.upsertMirror('clientes', id, {
      'id': id,
      'nombre': 'Error M2 $id',
      'estado': 'activo',
      'pagado_hasta': '2027-06-01',
      'telefono': '58112233',
      'carnet': '900115',
      'sexo': 'M',
    }, 1);
    await LocalDb.instance.upsertMirror('pagos', 9000 + id, {
      'id': 9000 + id,
      'cliente_id': id,
      'fecha': '2026-11-01',
      'monto': 2000,
      'metodo': 'efectivo',
      'periodo': 'mensual',
    }, 1);
  });
}

Future<void> _abrirFicha(WidgetTester tester, int id) async {
  await tester.pumpWidget(MaterialApp(
    theme: AppTema.claro(),
    home: FichaScreen(clienteId: id),
  ));
  await tester.pump();
  await _drenar(tester);
}

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'M2-08a · BD de pagos caída: la ficha pinta error '
      'con reintento, no el esqueleto eterno', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _sembrarCliente(tester, 88);
    await tester.runAsync(() async {
      final db = await LocalDb.instance.db;
      await db.execute('DROP TABLE IF EXISTS pagos');
    });
    jornadaViewport(tester);

    await _abrirFicha(tester, 88);

    expect(find.text('No se pudo cargar la ficha'), findsOneWidget);
    expect(find.text('Reintentar'), findsWidgets);
    expect(find.byType(SkeletonFicha), findsNothing,
        reason: 'el esqueleto no puede ser el estado final '
            'de un fallo');
    await _quemarTimers(tester);
  });

  testWidgets(
      'M2-08b · mediciones caídas: la ficha abre y la '
      'tarjeta enseña su error, no «Sin medidas»',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _sembrarCliente(tester, 89);
    await tester.runAsync(() async {
      final db = await LocalDb.instance.db;
      await db.execute('DROP TABLE IF EXISTS cliente_mediciones');
    });
    jornadaViewport(tester);

    await _abrirFicha(tester, 89);

    // La ficha cargó (el fallo de mediciones es tolerado).
    expect(find.text('Error M2 89'), findsWidgets);
    expect(find.text('No se pudo cargar la ficha'), findsNothing);

    // La tarjeta de medidas vive en «Progreso y Marcas».
    await tester.tap(find.text('Progreso y Marcas'));
    await _drenar(tester);

    // La tarjeta de medidas recibió null y cargó por sí
    // misma: su propio EstadoError, no el vacío falso.
    // (Arrastre acotado hasta que la lista perezosa la
    // construya; scrollUntilVisible se colgó en esta VM.)
    final tarjeta = find.byType(TarjetaMedidas);
    for (var i = 0; i < 15 && tarjeta.evaluate().isEmpty; i++) {
      await tester.drag(
          find.byType(Scrollable).first, const Offset(0, -300));
      await _drenar(tester);
    }
    expect(tarjeta, findsOneWidget);
    await _drenar(tester);
    expect(find.text('Sin medidas registradas todavía.'),
        findsNothing,
        reason: 'un fallo de lectura no puede afirmarse '
            'como «sin medidas»');
    expect(
        find.descendant(
            of: tarjeta, matching: find.byType(EstadoError)),
        findsOneWidget);
    await _quemarTimers(tester);
  });
}
