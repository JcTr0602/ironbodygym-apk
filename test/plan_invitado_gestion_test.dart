// Plan nutricional del INVITADO desde Gestión (pieza preparada
// contra la 1.41 para fundir tras la 1.42), con la regla A3 de
// Hydrogen ADJUDICADA como diseño cerrado:
// 1) destino con TIPO SELLADO (cliente vs invitado);
// 2) distintivo visible «INVITADO · App Plus»;
// 3) carga por obtener_plan_invitado: nulo/forma rara = FALLO
//    de carga (guardado bloqueado, reintentar), existe=false =
//    «sin plan todavía» (editor vacío editable);
// 4) modo invitado BLOQUEADO si ya se convirtió en cliente.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/editor_plan_nutricional.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _src(String p) => File(p).readAsStringSync();

/// Espera activa al estilo de la bandeja: la carga del
/// editor habla con Supabase (aquí, un puerto muerto) y su
/// futuro solo avanza intercalando tiempo real y pumps.
Future<bool> _esperarTexto(WidgetTester tester, String texto,
    {int intentos = 20}) async {
  for (var i = 0; i < intentos; i++) {
    if (find.textContaining(texto).evaluate().isNotEmpty) return true;
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  return find.textContaining(texto).evaluate().isNotEmpty;
}

void main() {
  group('A3.1 tipo sellado PlanDestino', () {
    test('cada subtipo lleva solo su id', () {
      const c = PlanDestinoCliente('123');
      const i = PlanDestinoInvitado('uuid-1');
      expect(c.clienteId, '123');
      expect(i.invitadoId, 'uuid-1');
      expect(c, isA<PlanDestino>());
      expect(i, isA<PlanDestino>());
      expect(c, isNot(isA<PlanDestinoInvitado>()));
      expect(i, isNot(isA<PlanDestinoCliente>()));
    });

    test('los constructores del editor sellan el destino', () {
      final w = EditorPlanNutricional(
          clienteId: '7', nombreCliente: 'Ana');
      expect(w.destino, isA<PlanDestinoCliente>());
      expect(w.esInvitado, isFalse);
      final g = EditorPlanNutricional.invitado(
          invitadoId: 'uuid-9', nombreInvitado: 'Neo');
      expect(g.destino, isA<PlanDestinoInvitado>());
      expect(g.esInvitado, isTrue);
      expect(g.invitadoConvertido, isFalse);
      final conv = EditorPlanNutricional.invitado(
          invitadoId: 'uuid-9',
          nombreInvitado: 'Neo',
          invitadoConvertido: true);
      expect(conv.invitadoConvertido, isTrue);
    });
  });

  group('paramsGuardarPlanInvitado (contrato guardar_plan_invitado)',
      () {
    test('detalle = jsonb objeto con el Markdown en contenido', () {
      final p = paramsGuardarPlanInvitado(
        invitadoId: '11111111-2222-3333-4444-555555555555',
        objetivo: '  bajar de peso ',
        contenido: 'DESAYUNO\n...',
      );
      expect(p['p_invitado_id'],
          '11111111-2222-3333-4444-555555555555');
      expect(p['p_objetivo'], 'bajar de peso');
      // Formato exacto del servidor (batería del carril):
      // detalle:{contenido:'…'} — espejo de sync_planes_
      // nutricionales y forma que exige la validación A4.
      expect(p['p_detalle'], {'contenido': 'DESAYUNO\n...'});
      // 1.44 PLAN-MACROS: el contrato vivo suma los 4
      // parámetros de macros (null = conservar en el
      // servidor); sin macros tecleados viajan en null.
      expect(p.keys.toSet(), {
        'p_invitado_id',
        'p_objetivo',
        'p_detalle',
        'p_kcal',
        'p_proteina_g',
        'p_carbohidratos_g',
        'p_grasas_g',
        // 1.46 · G146-01 (S-02): el contrato suma
        // p_limpiar_macros (false por defecto =
        // conservar, como hasta la 1.45).
        'p_limpiar_macros',
      });
      expect(p['p_kcal'], isNull);
      expect(p['p_proteina_g'], isNull);
      expect(p['p_limpiar_macros'], isFalse);
    });

    // 1.46 · G146-01 (S-02): con la limpieza pedida, el
    // parámetro viaja en true (el servidor ASIGNA los
    // macros tal como llegan, null incluido).
    test('limpiarMacros: true viaja al contrato', () {
      final p = paramsGuardarPlanInvitado(
        invitadoId: '11111111-2222-3333-4444-555555555555',
        objetivo: 'subir de peso',
        contenido: 'PLAN',
        limpiarMacros: true,
      );
      expect(p['p_limpiar_macros'], isTrue);
    });

    // 1.46 · G146-02 (S-06): la vía de cliente por fin
    // lee el objetivo que obtener_plan_cliente devuelve.
    test('interpretarObtenerPlanCliente lee el objetivo',
        () {
      final c = interpretarObtenerPlanCliente({
        'existe': true,
        'objetivo': 'Ganar masa muscular',
        'detalle': {'contenido': 'PLAN'},
        'kcal': 2000,
      });
      expect(c, isA<CargaPlanClienteConPlan>());
      final plan = c as CargaPlanClienteConPlan;
      expect(plan.objetivo, 'Ganar masa muscular');
      expect(plan.macros.kcal, 2000);
    });
  });

  group('A3.3 interpretarObtenerPlanInvitado', () {
    test('nulo = FALLO de carga (nunca vacío editable)', () {
      expect(interpretarObtenerPlanInvitado(null),
          isA<CargaPlanInvitadoFallo>());
    });

    test('forma inesperada = FALLO de carga', () {
      expect(interpretarObtenerPlanInvitado('texto'),
          isA<CargaPlanInvitadoFallo>());
      expect(interpretarObtenerPlanInvitado(const []),
          isA<CargaPlanInvitadoFallo>());
      expect(interpretarObtenerPlanInvitado({'objetivo': 'x'}),
          isA<CargaPlanInvitadoFallo>());
    });

    test('existe=false = sin plan todavía (vacío editable)', () {
      expect(interpretarObtenerPlanInvitado({'existe': false}),
          isA<CargaPlanInvitadoSinPlan>());
    });

    test('existe=true = plan cargado (detalle objeto)', () {
      final c = interpretarObtenerPlanInvitado({
        'existe': true,
        'objetivo': 'ganar masa',
        'detalle': {'contenido': 'ALMUERZO\n...', 'kcal': 2800},
        'creado_por': 'Jc',
        'actualizado_en': '2026-12-01T10:00:00Z',
      });
      expect(c, isA<CargaPlanInvitadoConPlan>());
      final plan = c as CargaPlanInvitadoConPlan;
      expect(plan.objetivo, 'ganar masa');
      expect(plan.contenido, 'ALMUERZO\n...');
      expect(plan.creadoPor, 'Jc');
      expect(plan.actualizadoEn, isNotNull);
    });

    test('detalle como string también se lee (tolerancia)', () {
      final c = interpretarObtenerPlanInvitado({
        'existe': true,
        'objetivo': 'x',
        'detalle': 'CENA\n...',
      }) as CargaPlanInvitadoConPlan;
      expect(c.contenido, 'CENA\n...');
    });
  });

  group('A3 cableado (fuente)', () {
    final editor = _src('lib/ui/editor_plan_nutricional.dart');

    test('A3.2 distintivo «INVITADO · App Plus» visible', () {
      expect(editor, contains('INVITADO · App Plus'));
    });

    test('A3.3 la carga del invitado va por obtener_plan_invitado',
        () {
      expect(editor, contains("'obtener_plan_invitado'"));
      expect(editor, contains('interpretarObtenerPlanInvitado'));
      // Ya NO se lee la tabla directa desde el editor.
      expect(editor, isNot(contains("from('sync_planes_invitados')")));
    });

    test('A3.4 bloqueo por convertido cableado en el editor', () {
      expect(editor, contains('_bloqueadoConvertido'));
      expect(editor, contains('Este invitado ya es cliente'));
      expect(editor, contains('invitadoConvertido'));
    });

    test('el guardado sellado: invitado→su RPC, cliente→la suya',
        () {
      expect(editor, contains("'guardar_plan_invitado'"));
      expect(editor, contains('PlanDestinoInvitado'));
      // La vía cliente queda intacta.
      expect(editor, contains("'guardar_plan_nutricional'"));
      expect(editor, contains("'obtener_plan_cliente'"));
    });

    test('la ficha pasa la marca de convertido al editor', () {
      final s = _src('lib/ui/invitados.dart');
      expect(s, contains("Text('Plan nutricional')"));
      expect(s, contains('EditorPlanNutricional.invitado('));
      expect(s, contains('invitadoConvertido: d.convertido'));
    });
  });

  // Panel Neon 1.42 (P3-H9): los bloqueos A3.3/A3.4 en
  // COMPORTAMIENTO, no solo en contains() sobre el fuente:
  // se monta el editor de verdad y se comprueba lo que el
  // usuario ve y lo que NO puede hacer. Si alguien invierte
  // la condición de _bloqueadoConvertido o deja Guardar
  // activo tras un fallo de carga, estos tests lo cazan.
  group('A3 widget — bloqueos reales del editor', () {
    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      // BD real: el editor registra el fallo en AppLog y
      // su volcado periódico necesita la BD; sin ella el
      // temporizador de reintento queda pendiente al
      // cerrar el test.
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      await LocalDb.instance.db;
      // Puerto muerto: toda RPC falla por transporte, que
      // es exactamente el escenario de «fallo de carga».
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    });

    testWidgets('convertido: la vista es el bloqueo, sin '
        'editor ni Guardar', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: EditorPlanNutricional.invitado(
          invitadoId: 'uuid-9',
          nombreInvitado: 'Neo',
          invitadoConvertido: true,
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Este invitado ya es cliente'), findsOneWidget,
          reason: 'el bloqueo se PINTA, no solo está en el '
              'fuente');
      expect(find.textContaining('INVITADO · App Plus'), findsOneWidget,
          reason: 'A3.2 en comportamiento: el distintivo '
              'visible también en la vista bloqueada');
      expect(find.byTooltip('Guardar'), findsNothing,
          reason: 'sin botón de guardar para un convertido');
      expect(find.byType(TextField), findsNothing,
          reason: 'sin campo editable: nada que teclear ni '
              'pisar');
      expect(tester.takeException(), isNull);
    });

    testWidgets('fallo de carga: error con reintento, '
        'editor no editable y Guardar ausente', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: EditorPlanNutricional.invitado(
          invitadoId: 'uuid-9',
          nombreInvitado: 'Neo',
        ),
      ));
      expect(await _esperarTexto(tester, 'No se pudo cargar el plan'),
          isTrue,
          reason: 'la RPC cae (puerto muerto) y el editor '
              'cae a su estado de fallo, no a un formulario '
              'vacío guardable');
      expect(find.byTooltip('Guardar'), findsNothing,
          reason: 'con _falloCarga no hay guardado posible');
      expect(find.byType(TextField), findsNothing,
          reason: 'sin campos: no se puede teclear encima '
              'del plan que el servidor sí tiene');
      expect(find.textContaining('Reintentar'), findsOneWidget,
          reason: 'el fallo ofrece reintento, no un callejón');
      expect(tester.takeException(), isNull);
      // Vaciado: el aviso del fallo (snack) deja su
      // temporizador en la zona de test; se agota para el
      // invariante de cierre.
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold)))
          .hideCurrentSnackBar();
      await tester.pump(const Duration(seconds: 20));
    });
  });
}
