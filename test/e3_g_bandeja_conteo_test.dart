/// E3-G (dirección G-A, aprobada por Jc el
/// 2026-11-26) — la bandeja directa y los contratos
/// de fuente de la organización nueva de la
/// principal de Gestión:
///
/// - La bandeja «Por Decidir» reporta su TOTAL de
///   decisiones verificadas por el canal nuevo
///   (alCambiarConteo): la cabecera «N cosas te
///   esperan» del bloque Acción suma ese total sin
///   duplicar la foto de la bandeja en Home.
/// - Los contratos fijan la organización G-A en la
///   fuente: bloque Acción fundido que abre, banda
///   grafito de dinero, rejilla de puertas con cada
///   destino UNA vez, y las jubilaciones (rótulos
///   numerados, puerta duplicada, tarjetas sueltas
///   del Buzón/dinero/mes y el Par Operativo).
///
/// Archivo sin BD a propósito (la bandeja recibe sus
/// cargadores inyectados y los contratos leen
/// archivos): el arnés de la Home ensamblada deja la
/// BD bloqueada entre tests del mismo proceso.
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

  testWidgets('bandeja directa: alCambiarConteo '
      'reporta el total verificado (locales + arqueos '
      '+ remotas)', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final conteos = <int>[];
    var contenido = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: BandejaPorDecidir(
            incidencias: 2,
            onIr: (_) {},
            embebida: true,
            cargarRemotas: () async =>
                const ConteosRemotosPorDecidir(
                    vales: 1, plus: 2, comunidad: 0),
            cargarCongelaciones: () async =>
                (ok: true, pendientes: 3),
            cargarArqueos: () async => [
              {'nombre': 'Gabriel', 'cup': 6500.0, 'usd': 0.0},
            ],
            cargarCatalogo: () async => 0,
            alCambiarContenido: (v) => contenido = v,
            alCambiarConteo: conteos.add,
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    // locales = incidencias 2 + congelaciones 3 +
    // catálogo 0 = 5; arqueos = 1; remotas
    // verificadas = 1 + 2 + 0 = 3. Total = 9.
    expect(contenido, isTrue,
        reason: 'la bandeja tiene contenido visible');
    expect(conteos, isNotEmpty,
        reason: 'el canal de conteo avisó al '
            'contenedor');
    expect(conteos.last, 9,
        reason: 'el total reportado es el del titular '
            'de la bandeja: 5 locales + 1 arqueo + 3 '
            'remotas verificadas');
    expect(tester.takeException(), isNull);
  });

  testWidgets('bandeja directa: en cero verificado '
      'el conteo no se infla (sin avisos espurios)',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final conteos = <int>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: BandejaPorDecidir(
            incidencias: 0,
            onIr: (_) {},
            embebida: true,
            cargarRemotas: () async =>
                const ConteosRemotosPorDecidir(
                    vales: 0, plus: 0, comunidad: 0),
            cargarCongelaciones: () async =>
                (ok: true, pendientes: 0),
            cargarArqueos: () async => const [],
            cargarCatalogo: () async => 0,
            alCambiarConteo: conteos.add,
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    // En cero la bandeja embebida no pinta nada y el
    // conteo reportado —si avisó— es 0: la cabecera
    // del bloque Acción jamás suma un pendiente
    // inventado.
    expect(find.byType(BandejaPorDecidir), findsOneWidget);
    expect(conteos.where((n) => n != 0), isEmpty,
        reason: 'ningún aviso de conteo trae un '
            'número distinto de cero');
    expect(tester.takeException(), isNull);
  });

  test('contratos de fuente de la organización G-A',
      () {
    final home = File('lib/ui/home.dart').readAsStringSync();

    // Las tres especies visuales de G-A existen.
    expect(home, contains('_bloqueAccion()'),
        reason: 'el bloque Acción fundido existe');
    expect(home, contains('_bandaDinero()'),
        reason: 'la banda de dinero existe');
    expect(home, contains('_rejillaPuertas('),
        reason: 'la rejilla de puertas existe');
    expect(home, contains("ValueKey('hoy-banda-dinero')"));
    expect(home, contains("ValueKey('hoy-puertas')"));
    expect(home, contains('cosas te esperan'),
        reason: 'la cabecera del bloque Acción lleva '
            'el conteo total');
    expect(home, contains('TE ESPERA'));
    expect(home, contains('EL DINERO'));
    // Las dos bandas (dueño y entrenador) visten la
    // superficie grafito de la casa.
    expect('color: AppColores.grafitoTactico'
        .allMatches(home)
        .length, greaterThanOrEqualTo(2),
        reason: 'banda del dueño y banda del '
            'entrenador comparten la superficie '
            'grafito');

    // La puerta «Todas las secciones» vive UNA sola
    // vez en la principal: su celda de la rejilla.
    expect("ValueKey('home-todas-secciones')"
        .allMatches(home)
        .length, 1,
        reason: 'la puerta duplicada murió: una sola '
            'celda con la llave de siempre');
    expect(home, isNot(contains('PuertaTodasSecciones(')));
    expect(home, isNot(contains('PuertaTodasSeccionesFina(')));
    expect(home, isNot(contains('home-todas-secciones-fija')));

    // Las jubilaciones de la organización anterior.
    expect(home, isNot(contains('_zonaDinero()')));
    expect(home, isNot(contains('_zonaPulso()')));
    expect(home, isNot(contains('_zonaAccion()')));
    expect(home, isNot(contains('_tarjetaBuzon()')));
    expect(home, isNot(contains('_parOperativo()')));
    expect(home, isNot(contains("ValueKey('hoy-buzon')")));
    expect(home, isNot(contains("ValueKey('hoy-par-operativo')")));
    expect(home, isNot(contains("ValueKey('hoy-informe')")));
    // Sin rótulos numerados: cada bloque se nombra
    // por lo que es. (Las frases sobreviven solo en el
    // comentario que documenta su jubilación; el
    // contrato es la LLAMADA al pintor jubilado.)
    expect(home, isNot(contains("_etiquetaZona('1 · El dinero de hoy'")));
    expect(home, isNot(contains("_etiquetaZona('2 · Requiere tu acción'")));
    expect(home, isNot(contains("_etiquetaZona('3 · Tu mes'")));
    expect(home, isNot(contains('_etiquetaZona(')));

    // El orden en la vista del dueño: 1.41 (pieza 5,
    // veredicto de campo de Jc 2026-11-30) — el slot
    // del dinero precede al de la acción («Te
    // espera») y las puertas cierran. Deroga el orden
    // G-A de la 1.40 («primero la mano, después el
    // dinero»), revertido por Jc sobre su captura.
    final iAccion = home.indexOf("ValueKey('hoy-accion')");
    final iDinero = home.indexOf("ValueKey('hoy-finanzas')");
    final iPuertas = home.indexOf("ValueKey('hoy-puertas-slot')");
    expect(iDinero, greaterThanOrEqualTo(0));
    expect(iAccion, greaterThan(iDinero),
        reason: '1.41: el dinero primero, «Te espera» '
            'después');
    expect(iPuertas, greaterThan(iAccion),
        reason: 'las puertas cierran la pila');
  });
}
