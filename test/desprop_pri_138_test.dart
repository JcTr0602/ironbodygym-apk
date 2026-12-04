/// 1.38 · Propuestas DES de la zona PRI (Principal y
/// superficies restantes), aprobadas por Jc el 2026-11-21
/// e implementadas en la rama gestion-138-desprop-pri
/// (sobre la Principal restaurada de alcance):
///
/// - DES-PR-04: la Zona 3 se llama «3 · Tu mes».
/// - DES-PR-05: la Zona 3 no se construye con el mes en
///   cero.
/// - DES-PR-06: la puerta «Todas las secciones» tiene su
///   fila fina fija bajo la línea de contexto.
/// - DES-PR-07: el índice agrupa en UNA tarjeta por grupo
///   con Divider; grupos plegables salvo el primero.
/// - DES-PR-08: el resumen de Auditoría dice solo
///   «Viendo N de M de hoy» (contrato de fuente).
/// - DES-PR-09: en el detalle de día de Mi Día, el
///   selector Hoy/Por mes se oculta.
/// - DES-PR-10: Papelera — «Recuperar» única acción
///   visible, «Renovar» en el menú; Vista previa con
///   título fijo (contrato de fuente).
/// - DES-PR-11: el modal del PIN vive sobre DialogoApp.
/// - DES-PR-12: los rangos de Actividad y de Auditoría
///   por persona van plegados tras su botón-resumen.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/app_log.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/actividad_cliente.dart';
import 'package:ironbody_gym/ui/auditoria_persona.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/home.dart';
import 'package:ironbody_gym/ui/indice_secciones.dart';
import 'package:ironbody_gym/ui/mi_dia.dart';
import 'package:ironbody_gym/ui/modal_pin_acceso.dart';
import 'package:ironbody_gym/ui/papelera.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('Principal del dueño', () {
    testWidgets(
        'DES-PR-05/06 · sin mes en cero no hay filas del '
        'mes, y la puerta a las secciones vive en la '
        'rejilla (G-A)', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: HomeScreen()));
      // Se espera a la vista viva (la rejilla solo se
      // monta cuando _cargar aterriza) y a que las
      // lecturas del mes se asienten: afirmar antes
      // cazaba el estado «sin leer», que por M1-03a NO
      // es un cero y sí monta la superficie.
      // 1.42: la tarjeta de Invitados·Plus insertada en
      // el Mostrador desplaza la rejilla entera fuera
      // del tramo construido de la lista perezosa; la
      // espera se ancla en la línea de contexto
      // ('home-personalizar'), que abre el cuerpo ya
      // cargado, y la celda se trae a la vista con
      // scrollUntilVisible más abajo, como ya
      // reconciliaba ADJ-TIPO-02.
      await jornadaEsperar(
          tester, find.byKey(const ValueKey('home-personalizar')));
      await jornadaDrenar(tester, vueltas: 10);
      // PR-05: BD vacía → las cifras LOCALES de hoy en
      // cero no existen (ni cobrado ni por recoger) y
      // las llaves de la Zona 3 jubilada tampoco.
      expect(find.byKey(const ValueKey('hoy-dinero')),
          findsNothing);
      expect(find.byKey(const ValueKey('hoy-por-recoger')),
          findsNothing);
      expect(find.byKey(const ValueKey('hoy-pulso')),
          findsNothing);
      expect(find.byKey(const ValueKey('hoy-informe')),
          findsNothing);
      // La banda del mes: en este arnés el lote del mes
      // lee null (no hay servidor), así que por M1-03a
      // —un fallo de lectura NO es un cero— la banda
      // puede existir SOLO con su fila honesta de «sin
      // leer», jamás con cifras presentadas como
      // frescas. (Paridad medida: sobre la base este
      // mismo test caía porque «hoy-pulso» SÍ se
      // montaba, por la misma causa; la ausencia total
      // con cero VERIFICADO la fija el contrato de
      // fuente de C4-02: slot anulable sin hueco.)
      if (find
          .byKey(const ValueKey('hoy-banda-dinero'))
          .evaluate()
          .isNotEmpty) {
        final honesta = find
                .text('No se pudo leer el conteo del mes')
                .evaluate()
                .isNotEmpty ||
            find
                .text('No se pudo leer el neto del mes')
                .evaluate()
                .isNotEmpty;
        expect(honesta, isTrue,
            reason: 'la banda en este arnés solo puede '
                'ser la superficie «sin leer» de M1-03a');
      }
      // PR-06 (forma G-A): la puerta a las secciones es
      // una celda de la rejilla de puertas — visible sin
      // bajar al pie del Mostrador — y la fila fina fija
      // duplicada está jubilada.
      // Reconciliado con ADJ-TIPO-02 (1.40): con el
      // cuerpo en Barlow, la principal crece unos dp y al
      // asentar la rejilla queda fuera del tramo
      // construido de la lista perezosa (en producción se
      // llega bajando, como siempre); la garantía — la
      // puerta vive EN la rejilla — se afirma trayéndola
      // a la vista antes de contar.
      await tester.scrollUntilVisible(
          find.byKey(const ValueKey('home-todas-secciones')),
          120);
      await tester.pump();
      expect(
          find.byKey(
              const ValueKey('home-todas-secciones')),
          findsOneWidget);
      expect(
          find.byKey(
              const ValueKey('home-todas-secciones-fija')),
          findsNothing);
      expect(tester.takeException(), isNull);
      // Cierre 1.43: drenar el temporizador de vaciado
      // de AppLog (2 s) que arma el registro del fallo
      // del refresco de la oferta del actualizador al
      // entrar en la principal; sin drenaje, el
      // invariante del arnés lo cobra como
      // «temporizador pendiente» al cerrar el test.
      await tester.runAsync(() async {
        await AppLog.reiniciar();
      });
    });

    test('DES-PR-04 · el mes vive en el pie de la banda, '
        'sin rótulo numerado (G-A)', () {
      // Reconciliación E3-G (dirección G-A aprobada por
      // Jc el 2026-11-26, REDISENO_PRINCIPAL_MEDALLAS.md
      // §3): la Zona 3 «Tu mes» se jubiló como bloque —
      // sus dos filas son el pie de la banda «EL
      // DINERO» y los rótulos numerados desaparecen.
      final fuente =
          File('lib/ui/home.dart').readAsStringSync();
      expect(fuente.contains("titulo: 'Pagaron el mes'"),
          isTrue);
      expect(fuente.contains('_etiquetaZona('), isFalse);
      expect(
          fuente.contains("_etiquetaZona('3 · Tu mes'"),
          isFalse,
          reason: 'el rótulo numerado como LLAMADA murió '
              '(la frase sobrevive solo en un comentario '
              'que documenta su jubilación)');
    });

    test('DES-PR-08 · el resumen de Auditoría ya no cuenta '
        'los pendientes de sync', () {
      final fuente =
          File('lib/ui/auditoria.dart').readAsStringSync();
      expect(fuente.contains('\$pendientes pendientes'),
          isFalse);
      expect(fuente.contains('Viendo \$opsHoy de \$_totalHoy '
          'de hoy'), isTrue);
    });

    test('DES-PR-10b · Vista previa con título fijo', () {
      final fuente = File('lib/ui/vista_previa_cliente.dart')
          .readAsStringSync();
      expect(fuente.contains("const Text('Vista previa')"),
          isTrue);
      expect(fuente.contains('Vista previa: \$'),
          isFalse);
    });
  });

  testWidgets(
      'DES-PR-07 · el índice: una tarjeta por grupo y '
      'pliegue salvo el primero', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
        home: IndiceSeccionesScreen()));
    await jornadaDrenar(tester, vueltas: 10);
    expect(find.text('CAJA Y DINERO'), findsOneWidget);
    // Las filas se separan con Divider dentro de su
    // tarjeta de grupo.
    expect(find.byType(Divider), findsWidgets);
    // El segundo grupo se pliega tocando su cabecera y
    // sus filas salen del árbol.
    final grupos = gruposResueltosIndice();
    expect(grupos.length, greaterThan(1));
    final segundo = grupos[1];
    final filaSegunda = find.byKey(
        ValueKey('indice-${segundo.funciones.first.id}'));
    final cabeceraSegunda =
        find.text(segundo.titulo.toUpperCase());
    await tester.scrollUntilVisible(cabeceraSegunda, 200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(cabeceraSegunda);
    await jornadaDrenar(tester, vueltas: 4);
    expect(filaSegunda, findsNothing,
        reason: 'plegado, la fila sale del árbol');
    // Y se despliega de nuevo con el mismo toque.
    await tester.tap(cabeceraSegunda);
    await jornadaDrenar(tester, vueltas: 4);
    await tester.scrollUntilVisible(filaSegunda, 240,
        scrollable: find.byType(Scrollable).first);
    expect(filaSegunda, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-PR-09 · Mi Día: en el detalle de día no hay '
      'selector Hoy/Por mes', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: MiDiaScreen()));
    await jornadaDrenar(tester, vueltas: 12);
    expect(find.byType(SegmentedButton<int>), findsOneWidget);
    await tester.tap(find.text('Por mes'));
    await jornadaDrenar(tester, vueltas: 8);
    // La fila de hoy (siempre presente en la vista de
    // mes, aunque vaya en cero) abre su detalle.
    await tester.tap(find.textContaining('(hoy)'));
    await jornadaDrenar(tester, vueltas: 8);
    expect(find.byType(SegmentedButton<int>), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-PR-10a · Papelera: «Recuperar» visible y '
      '«Renovar» en el menú de la fila', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('clientes', 601, {
        'id': 601,
        'nombre': 'Cliente En Papelera',
        // La Papelera lista los INACTIVOS
        // (clientesInactivos → mirrorPorEstado).
        'estado': 'inactivo',
        'telefono': '58116601',
        'pagado_hasta': '2026-11-01',
      }, 1);
    });
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: PapeleraScreen()));
    await jornadaDrenar(tester, vueltas: 12);
    expect(find.text('Recuperar'), findsOneWidget);
    expect(find.text('Renovar'), findsNothing);
    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await jornadaDrenar(tester, vueltas: 4);
    expect(find.text('Recuperar y renovar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-PR-11 · el modal del PIN se monta sobre '
      'DialogoApp', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: FilledButton(
              onPressed: () => mostrarModalPin(
                  ctx, '1234', '58112233', 'Ana Prueba'),
              child: const Text('Abrir modal'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Abrir modal'));
    await jornadaDrenar(tester, vueltas: 6);
    expect(find.byType(DialogoApp), findsOneWidget);
    expect(find.text('PIN de acceso'), findsOneWidget);
    expect(find.text('1234'), findsOneWidget);
    expect(find.text('Copiar PIN'), findsOneWidget);
    expect(find.text('Ya lo envié (Cerrar)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-PR-12 · Actividad (ficha): el rango va tras su '
      'botón, sin fila de chips', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: SeccionActividadAppClientes(
                clienteIdFijo: 601))));
    await jornadaDrenar(tester, vueltas: 10);
    expect(find.text('Rango: Todo'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    await tester.tap(find.text('Rango: Todo'));
    await jornadaDrenar(tester, vueltas: 4);
    expect(find.text('Últimos 7 días'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-PR-12 · Auditoría por persona: el período va '
      'tras su botón', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    // La pantalla lee las personas de la meta
    // 'usuarios_apk': sin ella se queda en su estado de
    // identidad no resuelta y no pinta el selector.
    await tester.runAsync(() async {
      await LocalDb.instance.setMeta(
          'usuarios_apk',
          jsonEncode([
            {
              'id': 'u-jc',
              'nombre': 'Jc',
              'telegram_id': 735772141,
              'activo': true,
            },
          ]));
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
        home: AuditoriaPersonaScreen()));
    await jornadaDrenar(tester, vueltas: 12);
    expect(find.text('Período: Mes'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
