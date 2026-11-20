/// 1.38 (alcance de secciones) — la restauración del
/// acceso a TODO lo consultable desde la principal:
///
/// - COMPLETITUD (puro): el índice «Todas las
///   secciones» contiene CADA función del catálogo del
///   Panel exactamente una vez, en el orden del propio
///   catálogo dentro de cada grupo. Sin huérfanas por
///   construcción: si mañana el catálogo gana una
///   función y el índice no la recoge, este test grita.
/// - COSTURA (widget, sesión falsa del dueño): la
///   puerta de la principal abre el índice; del índice,
///   «Cumpleaños» — el ejemplo de Jc — aterriza en
///   CumpleanosScreen; y un destino de pilar («Nómina
///   del mes») salta al Pilar Negocio con su pestaña,
///   cerrando el índice. Se afirma la NAVEGACIÓN y la
///   pantalla visible, no el contenido cargado.
/// - PUERTA DE ROL: sin sesión de dueño el índice se
///   cierra («Solo el dueño»), como el Hub de
///   Comunicación.
/// - CONTRATO DE FUENTE: la puerta vive en el
///   Mostrador (home.dart), tras las secciones, con su
///   ValueKey estable y gateada por esDueno — la Home
///   ensamblada no se monta en el arnés de la casa
///   (fallo preexistente adjudicado, ver home_d_137).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/cumpleanos.dart';
import 'package:ironbody_gym/ui/indice_secciones.dart';
import 'package:ironbody_gym/ui/marco.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/panel_buscador.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('completitud del índice', () {
    test('cada función del catálogo aparece exactamente una vez', () {
      final idsIndice = [
        for (final g in gruposIndiceSecciones) ...g.ids,
      ];
      final idsCatalogo = [
        for (final f in catalogoFuncionesPanel) f.id,
      ];
      expect(idsIndice.toSet(), idsCatalogo.toSet(),
          reason: 'el índice y el catálogo nombran el mismo universo');
      expect(idsIndice.length, idsCatalogo.length,
          reason: 'sin duplicadas ni omitidas: ${idsCatalogo.length} '
              'funciones en el catálogo');
      expect(idsIndice.length, idsIndice.toSet().length,
          reason: 'ningún id se repite entre grupos');
    });

    test('el orden dentro de cada grupo es el del catálogo', () {
      final ordenCatalogo = {
        for (var i = 0; i < catalogoFuncionesPanel.length; i++)
          catalogoFuncionesPanel[i].id: i,
      };
      for (final g in gruposIndiceSecciones) {
        final ordenes = [for (final id in g.ids) ordenCatalogo[id]!];
        final ordenado = [...ordenes]..sort();
        expect(ordenes, ordenado,
            reason: 'el grupo «${g.titulo}» conserva el orden '
                'en que el catálogo presenta sus funciones');
      }
    });

    test('los grupos resueltos no pierden ninguna función', () {
      final grupos = gruposResueltosIndice();
      expect(grupos.length, gruposIndiceSecciones.length);
      var total = 0;
      for (final g in grupos) {
        expect(g.funciones, isNotEmpty,
            reason: 'el grupo «${g.titulo}» no puede quedar vacío');
        total += g.funciones.length;
      }
      expect(total, catalogoFuncionesPanel.length,
          reason: 'ningún id del índice quedó sin resolver '
              'contra el catálogo');
    });
  });

  group('costura de navegación', () {
    setUpAll(jornadaSetUpAll);

    setUp(() {
      MarcoNav.reiniciar();
    });

    /// Monta una lanzadera con la puerta (como vive en
    /// el Mostrador) y la toca: puerta → índice.
    Future<void> montarPuertaEIndice(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              PuertaTodasSecciones(
                onTap: () => Navigator.of(tester.element(
                        find.byType(PuertaTodasSecciones)))
                    .push(RutaIron(
                        builder: (_) =>
                            const IndiceSeccionesScreen())),
              ),
            ],
          ),
        ),
      ));
      await tester.pump();
      await tester.tap(find.byType(PuertaTodasSecciones));
      await jornadaDrenar(tester);
      expect(find.byType(IndiceSeccionesScreen), findsOneWidget,
          reason: 'la puerta de la principal abre el índice');
    }

    testWidgets('puerta → índice → Cumpleaños visible', (tester) async {
      await jornadaSesionDueno(tester);
      await montarPuertaEIndice(tester);
      expect(find.text('CAJA Y DINERO'), findsOneWidget,
          reason: 'el índice abre por su primer grupo');
      final fila = find.byKey(const ValueKey('indice-cumpleanos'));
      await tester.scrollUntilVisible(fila, 240,
          scrollable: find.byType(Scrollable).first);
      await tester.pump();
      await tester.tap(fila);
      await jornadaDrenar(tester);
      expect(find.byType(CumpleanosScreen), findsOneWidget,
          reason: 'Cumpleaños aterriza en su pantalla');
      expect(find.byType(IndiceSeccionesScreen), findsNothing,
          reason: 'el índice se cierra al abrir el destino '
              '(resolvedor único de la Lupa)');
    });

    testWidgets('índice → «Nómina del mes» salta al Pilar Negocio',
        (tester) async {
      await jornadaSesionDueno(tester);
      await montarPuertaEIndice(tester);
      final fila = find.byKey(const ValueKey('indice-nomina'));
      await tester.scrollUntilVisible(fila, 240,
          scrollable: find.byType(Scrollable).first);
      await tester.pump();
      await tester.tap(fila);
      await jornadaDrenar(tester);
      expect(MarcoNav.destinoNegocio.value, 'nomina',
          reason: 'el destino de pilar se pide por MarcoNav');
      expect(MarcoNav.pilar.value, PilarGestion.negocio.index,
          reason: 'el marco salta al Pilar Negocio');
      expect(find.byType(IndiceSeccionesScreen), findsNothing,
          reason: 'el índice se cierra al saltar');
    });

    testWidgets('sin sesión de dueño, el índice se cierra',
        (tester) async {
      await jornadaSesionEntrenador(tester);
      await montarPuertaEIndice(tester);
      expect(find.text('Solo el dueño'), findsOneWidget,
          reason: 'el catálogo es del Panel del dueño: la '
              'pantalla se defiende sola, como el Hub de '
              'Comunicación');
      expect(
          find.byKey(const ValueKey('indice-cumpleanos')), findsNothing,
          reason: 'ninguna fila del índice se ofrece a un '
              'entrenador');
    });
  });

  group('contrato de fuente', () {
    test('la puerta vive en el Mostrador, tras las secciones', () {
      final fuente = File('lib/ui/home.dart').readAsStringSync();
      final posSecciones = fuente.indexOf('..._seccionesMostrador(esDueno)');
      final posPuerta = fuente.indexOf("ValueKey('home-todas-secciones')");
      expect(posSecciones, greaterThan(-1),
          reason: 'el Mostrador sigue componiendo sus secciones');
      expect(posPuerta, greaterThan(posSecciones),
          reason: 'la puerta «Todas las secciones» va tras las '
              'secciones del Mostrador, al final de la principal');
      expect(fuente.contains('PuertaTodasSecciones('), isTrue);
      expect(fuente.contains('_ir(const IndiceSeccionesScreen())'),
          isTrue,
          reason: 'la puerta abre el índice con la navegación '
              'de la casa (_ir)');
      final alrededor =
          fuente.substring(posPuerta - 400, posPuerta);
      expect(alrededor.contains('esDueno'), isTrue,
          reason: 'la puerta solo se monta para el dueño, '
              'como el Panel del que sale el catálogo');
    });
  });
}
