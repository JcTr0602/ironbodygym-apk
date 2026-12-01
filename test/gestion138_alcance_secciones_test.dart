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
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/admin.dart';
import 'package:ironbody_gym/ui/ajustes.dart';
import 'package:ironbody_gym/ui/cumpleanos.dart';
import 'package:ironbody_gym/ui/gastos.dart';
import 'package:ironbody_gym/ui/indice_secciones.dart';
import 'package:ironbody_gym/ui/marco.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/panel_buscador.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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
    setUpAll(() async {
      await jornadaSetUpAll();
      // ARGON-138 P1-M2 (corrección del arnés): las
      // pantallas con carga que abren las costuras del
      // contrato (Gastos, Ajustes) anotan en la bitácora
      // al cargar; sin factory ffi, el flush de AppLog
      // fallaba («databaseFactory not initialized») y su
      // Timer de reintento de 10 s quedaba pendiente al
      // cerrar el test. Con la BD ffi propia de la
      // batería, el flush escribe y no hay reintento.
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      LocalDb.nombreArchivoDbForzado =
          'test_138_alcance_secciones.db';
    });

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
      // ARGON-138 P1-M1: el índice ya NO se cierra al
      // entrar al destino — queda debajo, y al volver se
      // está otra vez en él (antes el cierre al entrar
      // disparaba el refresco de Home ANTES del trabajo
      // del destino y la principal quedaba vieja).
      await tester.pageBack();
      await jornadaDrenar(tester);
      expect(find.byType(IndiceSeccionesScreen), findsOneWidget,
          reason: 'al volver del destino se está otra vez '
              'en el índice');
    });

    // ARGON-138 P1-M1 (regresión): el Future de la ruta
    // del índice — del que Home cuelga su refresco al
    // volver — solo completa cuando el índice se cierra
    // de verdad, no al entrar al destino.
    testWidgets(
        'el refresco del llamador corre al cerrar el índice, '
        'no al entrar al destino', (tester) async {
      await jornadaSesionDueno(tester);
      var refrescos = 0;
      late BuildContext ctxLanzadera;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(builder: (c) {
            ctxLanzadera = c;
            return const SizedBox();
          }),
        ),
      ));
      // La lanzadera imita a Home._ir: empuja el índice y
      // engancha el «refresco» al Future de su ruta.
      Navigator.of(ctxLanzadera)
          .push(RutaIron(
              builder: (_) => const IndiceSeccionesScreen()))
          .then((_) => refrescos++);
      await jornadaDrenar(tester);
      final fila = find.byKey(const ValueKey('indice-cumpleanos'));
      await tester.scrollUntilVisible(fila, 240,
          scrollable: find.byType(Scrollable).first);
      await tester.pump();
      await tester.tap(fila);
      await jornadaDrenar(tester);
      expect(find.byType(CumpleanosScreen), findsOneWidget);
      expect(refrescos, 0,
          reason: 'con el destino abierto la ruta del '
              'índice sigue viva: el refresco no ha corrido');
      await tester.pageBack();
      await jornadaDrenar(tester);
      expect(find.byType(IndiceSeccionesScreen), findsOneWidget);
      expect(refrescos, 0,
          reason: 'de vuelta en el índice, aún sin '
              'refresco: corre al cerrarlo');
      await tester.pageBack();
      await jornadaDrenar(tester);
      expect(refrescos, 1,
          reason: 'al cerrar el índice, el refresco del '
              'llamador corre una vez, con el trabajo del '
              'destino ya hecho');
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

    // ── ARGON-138 P1-M2: contrato del resolvedor ──────
    // Los destinos que admin.dart documenta como atados
    // al estado del Panel (la Lupa «no puede abrir
    // igual») resuelven por el resolvedor único a su
    // casa nueva (salto de pilar o pantalla genérica):
    // cada uno se fija aquí con su efecto observable.
    // FIX-TIPOS-G41: «Tipos de pago» y «Datos bancarios»
    // ya NO resuelven a la pantalla genérica «Ajustes»
    // (destino equivocado, confirmado en campo): van al
    // Panel clásico con la sección pedida. Aquí se fija
    // el DESTINO y su parámetro (la costura de este
    // archivo: navegación y pantalla, no contenido
    // cargado — la carga pesada del Panel no completa
    // con la factory aislada de este arnés); la apertura
    // efectiva de la sección tras la carga se fija en
    // fix_tipos_g41_test.dart, con el arnés NoIsolate de
    // los tests del Panel (F501/papelera).

    Future<void> tocarFilaIndice(
        WidgetTester tester, String id) async {
      await jornadaSesionDueno(tester);
      await montarPuertaEIndice(tester);
      final fila = find.byKey(ValueKey('indice-$id'));
      await tester.scrollUntilVisible(fila, 240,
          scrollable: find.byType(Scrollable).first);
      await tester.pump();
      await tester.tap(fila);
      await jornadaDrenar(tester);
    }

    testWidgets('contrato: «Cierre de caja» salta a la Caja '
        'del Pilar Negocio', (tester) async {
      await tocarFilaIndice(tester, 'cierre_caja');
      expect(MarcoNav.destinoNegocio.value, 'caja',
          reason: 'el cierre atado al Panel resuelve a su '
              'casa nueva: la pestaña Caja del pilar');
      expect(MarcoNav.pilar.value, PilarGestion.negocio.index);
    });

    testWidgets('contrato: «Liquidar arqueo» salta a la Caja '
        'del Pilar Negocio', (tester) async {
      await tocarFilaIndice(tester, 'liquidar');
      expect(MarcoNav.destinoNegocio.value, 'caja');
      expect(MarcoNav.pilar.value, PilarGestion.negocio.index);
    });

    testWidgets('contrato: «Gastos» abre su pantalla',
        (tester) async {
      await tocarFilaIndice(tester, 'gastos');
      expect(find.byType(GastosScreen), findsOneWidget,
          reason: 'el gastos del índice es la pantalla de '
              'Gastos (no la sección atada al Panel)');
    });

    // FIX-TIPOS-G41: el destino de estos dos ids es el
    // Panel clásico con la sección pedida en
    // [AdminScreen.seccionInicial]; se lee el widget
    // empujado (también fuera de escena: cuando la
    // sección se abre, el Panel queda debajo).
    void expectDestinoSeccion(WidgetTester tester, String seccion) {
      expect(find.byType(AjustesScreen), findsNothing,
          reason: 'la pantalla genérica «Ajustes» ya no es '
              'el destino');
      final panel = tester.widget<AdminScreen>(
          find.byType(AdminScreen, skipOffstage: false));
      expect(panel.seccionInicial, seccion,
          reason: 'el Panel clásico se empuja con la '
              'sección «$seccion» pedida');
    }

    testWidgets('contrato: «Tipos de pago» abre el Panel '
        'clásico con su sección de tipos', (tester) async {
      await tocarFilaIndice(tester, 'tipos_pago');
      expectDestinoSeccion(tester, 'tipos');
    });

    testWidgets('contrato: «Datos bancarios» abre el '
        'Panel clásico con su sección de bancarios',
        (tester) async {
      await tocarFilaIndice(tester, 'bancarios');
      expectDestinoSeccion(tester, 'bancarios');
    });

    testWidgets('contrato: «Pago base» salta a Nómina del '
        'Pilar Negocio', (tester) async {
      await tocarFilaIndice(tester, 'pago_base');
      expect(MarcoNav.destinoNegocio.value, 'nomina');
      expect(MarcoNav.pilar.value, PilarGestion.negocio.index);
    });

    testWidgets('contrato: «Permisos explicados» abre su '
        'diálogo', (tester) async {
      await tocarFilaIndice(tester, 'permisos_explicados');
      expect(find.text('Permisos, en sencillo'), findsOneWidget,
          reason: 'el destino-diálogo del Panel resuelve '
              'al mismo diálogo desde el índice');
    });

    testWidgets('contrato: «Exportar CSV» salta a App y '
        'Reglas del Pilar Negocio', (tester) async {
      await tocarFilaIndice(tester, 'exportar_csv');
      expect(MarcoNav.destinoNegocio.value, 'reglas');
      expect(MarcoNav.pilar.value, PilarGestion.negocio.index);
    });

    testWidgets('contrato: «Exportar Excel» salta a App y '
        'Reglas del Pilar Negocio', (tester) async {
      await tocarFilaIndice(tester, 'exportar_excel');
      expect(MarcoNav.destinoNegocio.value, 'reglas');
    });

    testWidgets('contrato: «Bitácora» salta a App y Reglas '
        'del Pilar Negocio', (tester) async {
      await tocarFilaIndice(tester, 'bitacora');
      expect(MarcoNav.destinoNegocio.value, 'reglas');
    });
  });

  group('contrato del resolvedor (P1-M2, puro)', () {
    test('cada id del catálogo tiene su «case» en '
        'abrirFuncionLupa', () {
      final fuente =
          File('lib/ui/lupa_universal.dart').readAsStringSync();
      final inicio = fuente.indexOf('switch (id) {');
      expect(inicio, greaterThan(-1),
          reason: 'el resolvedor sigue siendo un switch '
              'por id');
      final fin = fuente.indexOf('return navegacion;', inicio);
      expect(fin, greaterThan(inicio));
      final trozo = fuente.substring(inicio, fin);
      final casos = RegExp(r"case '([a-z_0-9]+)':")
          .allMatches(trozo)
          .map((m) => m.group(1)!)
          .toSet();
      final faltan = [
        for (final f in catalogoFuncionesPanel)
          if (!casos.contains(f.id)) f.id,
      ];
      expect(faltan, isEmpty,
          reason: 'ids del catálogo sin resolución en el '
              'resolvedor único: $faltan');
    });
  });

  group('pie del Mostrador (P1-B2/B3)', () {
    test('la puerta vive en la rejilla, sin aire propio '
        'encima ni debajo (fuente)', () {
      // Reconciliación E3-G (dirección G-A aprobada por
      // Jc el 2026-11-26): la puerta final con su
      // acolchado propio (P1-B2/B3) se jubiló — la
      // puerta es una celda de la rejilla de puertas y
      // el aire lo manda la rejilla (su hueco) y el
      // slot de la vista, no la celda.
      final fuente = File('lib/ui/home.dart').readAsStringSync();
      final pos =
          fuente.indexOf("ValueKey('home-todas-secciones')");
      expect(pos, greaterThan(-1));
      final antes = fuente.substring(pos - 200, pos);
      expect(antes.contains('_puertaRejilla('), isTrue,
          reason: 'la puerta es una celda de la rejilla '
              'de puertas de G-A');
      final trozo = fuente.substring(pos, pos + 800);
      expect(
          trozo.contains(
              'AppEspacio.lg, 0, AppEspacio.lg, AppEspacio.lg'),
          isFalse,
          reason: 'la celda no lleva el acolchado de la '
              'puerta final jubilada (P1-B2 queda '
              'absorbido por la rejilla)');
    });

    testWidgets('la diana de 36 solo manda con shrinkWrap '
        '(el mecanismo de P1-B3)', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Row(children: [
            IconButton(
              key: const ValueKey('con-shrink'),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              padding: const EdgeInsets.all(8),
              constraints: const BoxConstraints(
                  minWidth: 36, minHeight: 36),
              icon: const Icon(Icons.tune_rounded, size: 20),
              onPressed: () {},
            ),
            IconButton(
              key: const ValueKey('sin-shrink'),
              padding: const EdgeInsets.all(8),
              constraints: const BoxConstraints(
                  minWidth: 36, minHeight: 36),
              icon: const Icon(Icons.tune_rounded, size: 20),
              onPressed: () {},
            ),
          ]),
        ),
      ));
      final con =
          tester.getSize(find.byKey(const ValueKey('con-shrink')));
      final sin =
          tester.getSize(find.byKey(const ValueKey('sin-shrink')));
      expect(con.height, 36,
          reason: 'con shrinkWrap la diana declarada manda');
      expect(sin.height, greaterThan(con.height),
          reason: 'sin shrinkWrap, el tapTargetSize del '
              'tema (48 en Material 3) anula las constraints '
              'de 36: la fila de la cabecera volvía a medir '
              'de más');
    });

    test('home.dart fija shrinkWrap en el botón de '
        'personalizar (fuente)', () {
      final fuente = File('lib/ui/home.dart').readAsStringSync();
      final pos =
          fuente.indexOf("ValueKey('mostrador-personalizar')");
      expect(pos, greaterThan(-1));
      final trozo = fuente.substring(pos, pos + 900);
      expect(
          trozo.contains('MaterialTapTargetSize.shrinkWrap'),
          isTrue,
          reason: 'la diana compacta de la cabecera lleva '
              'su shrinkWrap (P1-B3)');
    });

    test('la consulta muerta de los 7 días ya no corre en '
        'la carga del dueño (fuente, P1-B1)', () {
      final fuente = File('lib/ui/home.dart').readAsStringSync();
      expect(fuente.contains('? ingresosUltimos7Dias()'),
          isFalse,
          reason: 'el ternario que ejecutaba la consulta '
              'de la gráfica retirada desapareció del lote '
              'de carga; el hueco 21 va vacío');
    });
  });

  group('contrato de fuente', () {
    test('la puerta vive en el Mostrador, en la rejilla '
        'de puertas', () {
      // Reconciliación E3-G (dirección G-A aprobada por
      // Jc el 2026-11-26): la puerta ya no es una
      // tarjeta tras las secciones — es la última celda
      // de la rejilla de puertas, que las vistas montan
      // como último slot de la pila.
      final fuente = File('lib/ui/home.dart').readAsStringSync();
      final posSecciones = fuente.indexOf('..._seccionesMostrador(esDueno)');
      final posPuerta = fuente.indexOf("ValueKey('home-todas-secciones')");
      expect(posSecciones, greaterThan(-1),
          reason: 'el Mostrador sigue componiendo sus secciones');
      expect(posPuerta, greaterThan(posSecciones),
          reason: 'la puerta «Todas las secciones» vive '
              'en la rejilla que el Mostrador compone');
      expect(fuente.contains('PuertaTodasSecciones('), isFalse,
          reason: 'la tarjeta-puerta se jubiló en G-A');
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
