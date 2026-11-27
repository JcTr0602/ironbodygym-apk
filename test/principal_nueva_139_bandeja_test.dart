/// 1.39 — Principal NUEVA: la bandeja «Por Decidir»
/// directa y los contratos de fuente de la
/// composición nueva.
///
/// Archivo separado del de la Home ensamblada a
/// propósito: estos tests NO tocan la BD local (la
/// bandeja recibe sus cargadores inyectados y los
/// contratos leen archivos), y el arnés de la Home
/// deja la BD bloqueada entre tests del mismo
/// proceso (medido en la corrida de esta pieza: el
/// test de la bandeja, inocente, moría por timeout
/// heredando los bloqueos de la Home).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/por_decidir.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'bandeja directa: el arqueo con «Liquidar '
      'Arqueo» va ARRIBA de las filas; Pomos y '
      'Adelantos ya no son filas de la bandeja',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: BandejaPorDecidir(
            incidencias: 2,
            onIr: (_) {},
            cargarRemotas: () async =>
                const ConteosRemotosPorDecidir(
                    vales: 0, plus: 0, comunidad: 0),
            cargarCongelaciones: () async =>
                (ok: true, pendientes: 0),
            cargarArqueos: () async => [
              {'nombre': 'Gabriel', 'cup': 6500.0, 'usd': 10.0},
            ],
            cargarCatalogo: () async => 0,
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Efectivo de Gabriel'), findsOneWidget);
    expect(find.text('Liquidar Arqueo'), findsOneWidget);
    expect(find.text('Incidencias de sincronización'),
        findsOneWidget);
    // El arqueo queda por encima de la primera fila.
    expect(
        tester.getTopLeft(find.text('Efectivo de Gabriel')).dy,
        lessThan(tester
            .getTopLeft(find.text('Incidencias de sincronización'))
            .dy),
        reason: 'las filas de arqueo abren la bandeja '
            '(decisión del híbrido: Por Decidir con el '
            'arqueo arriba)');
    // Su único sitio es el Buzón (decisión de Jc).
    expect(find.text('Pomos por rellenar'), findsNothing);
    expect(find.text('Adelantos por responder'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('contratos de fuente de la composición nueva', () {
    final home = File('lib/ui/home.dart').readAsStringSync();
    final bandeja =
        File('lib/ui/por_decidir.dart').readAsStringSync();
    final indice =
        File('lib/ui/indice_secciones.dart').readAsStringSync();

    // Las piezas del híbrido existen en la principal.
    expect(home, contains('_tiraSegmentadaAlertas'));
    // E3-G (dirección G-A aprobada por Jc el 2026-11-26):
    // el Par Operativo se jubiló — sus dos celdas son
    // puertas de la rejilla, con la llave de su slot.
    expect(home, contains('_rejillaPuertas('));
    expect(home, contains("ValueKey('hoy-puertas')"));
    expect(home, isNot(contains('_parOperativo()')));
    expect(home, isNot(contains("ValueKey('hoy-par-operativo')")));
    expect(home, contains("ValueKey('home-dia-cero')"));
    expect(home, contains('_buzon.partes'));
    // La puerta suelta de datos al final del Mostrador
    // se jubiló: vive solo como celda de la rejilla.
    expect(home, isNot(contains('PuertaDatosTransferir(')));

    // En la bandeja, el bloque de arqueos precede al
    // despliegue de las filas.
    expect(bandeja.indexOf('_arqueos.take(2)'),
        lessThan(bandeja.indexOf('...filasBandeja')));

    // La tarjeta de cierre imprime el mapa de grupos.
    expect(indice, contains('secciones en total'));
    expect(indice, contains('gruposIndiceSecciones'));
  });
}
