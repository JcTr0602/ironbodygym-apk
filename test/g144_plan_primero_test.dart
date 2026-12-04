// 1.44 · GES-PLAN-PRIMERO: crear el PRIMER plan de un
// cliente desde el editor. Defecto vivo cazado por Jc en
// campo (2026-12-04, editor «Plan: Yosiel López» — cliente
// 234, sin fila en sync_planes_nutricionales): la RPC
// `obtener_plan_cliente` es RETURNS TABLE y sin plan activo
// devuelve CERO filas → PostgREST entrega una lista vacía →
// la guarda R3-M6-5 la trataba como fallo de carga y el
// editor jamás abría en blanco: crear el primer plan era
// imposible y «Reintentar» fallaba siempre.
//
// Contrato fijado:
// - lista vacía = consulta exitosa SIN plan → editor en
//   blanco en modo creación (sin _falloCarga);
// - respuesta nula, excepción/timeout y payload que no sea
//   Map en una lista no vacía = FALLO de carga (la guarda
//   anti-sobreescritura del Yunque queda intacta: un cliente
//   CON plan recibe su fila o una excepción, nunca cero
//   filas).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/editor_plan_nutricional.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Espera activa: la carga del editor habla con Supabase
/// (aquí, un puerto muerto) y su futuro solo avanza
/// intercalando tiempo real y pumps. Mismo patrón que
/// plan_invitado_gestion_test.dart.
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
  group('interpretarObtenerPlanCliente', () {
    test('lista VACÍA = sin plan (modo creación), no fallo', () {
      expect(interpretarObtenerPlanCliente(const <dynamic>[]),
          isA<CargaPlanClienteSinPlan>());
    });

    test('cliente CON plan: su fila carga contenido y macros', () {
      final c = interpretarObtenerPlanCliente([
        {
          'detalle': {'contenido': 'DESAYUNO\nHuevos'},
          'kcal': 2345,
          'proteina_g': 116,
          'carbos_g': 260,
          'grasas_g': 78,
          'actualizado_por': 'Jc',
          'creado_por': 'Jc',
          'actualizado_en': '2026-12-01T10:00:00',
        }
      ]);
      expect(c, isA<CargaPlanClienteConPlan>());
      final plan = c as CargaPlanClienteConPlan;
      expect(plan.contenido, 'DESAYUNO\nHuevos');
      expect(plan.macros.kcal, 2345);
      expect(plan.macros.proteinaG, 116);
      expect(plan.macros.carbosG, 260);
      expect(plan.macros.grasasG, 78);
      expect(plan.actualizadoPor, 'Jc');
      expect(plan.actualizadoEn, DateTime(2026, 12, 1, 10));
    });

    test('detalle como string suelto también carga', () {
      final c = interpretarObtenerPlanCliente([
        {'detalle': 'Plan en texto plano'}
      ]);
      expect(c, isA<CargaPlanClienteConPlan>());
      expect((c as CargaPlanClienteConPlan).contenido,
          'Plan en texto plano');
    });

    test('Map suelto (forma tolerada) carga como plan', () {
      final c = interpretarObtenerPlanCliente({
        'detalle': {'contenido': 'ALMUERZO'}
      });
      expect(c, isA<CargaPlanClienteConPlan>());
      expect((c as CargaPlanClienteConPlan).contenido, 'ALMUERZO');
    });

    test('respuesta NULA = fallo de carga', () {
      expect(interpretarObtenerPlanCliente(null),
          isA<CargaPlanClienteFallo>());
    });

    test('payload no-Map en lista NO vacía = fallo de carga', () {
      expect(interpretarObtenerPlanCliente(const ['basura']),
          isA<CargaPlanClienteFallo>());
      expect(interpretarObtenerPlanCliente(const [42]),
          isA<CargaPlanClienteFallo>());
    });

    test('payload escalar suelto = fallo de carga', () {
      expect(interpretarObtenerPlanCliente(42),
          isA<CargaPlanClienteFallo>());
      expect(interpretarObtenerPlanCliente('texto'),
          isA<CargaPlanClienteFallo>());
    });
  });

  // El guardado en modo creación ya lo cubre la vía normal
  // de _guardar (guardar_plan_nutricional inserta cuando no
  // hay plan previo); lo que este defecto rompía era la
  // CARGA. El widget de abajo fija la otra mitad del
  // contrato: un fallo real sigue mostrando la pantalla de
  // error actual, sin editor editable ni Guardar.
  group('widget — fallo de carga del cliente', () {
    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      await LocalDb.instance.db;
      // Puerto muerto: toda RPC falla por transporte.
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    });

    testWidgets('fallo simulado: error con reintento, editor '
        'no editable y Guardar ausente', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: EditorPlanNutricional(
          clienteId: '234',
          nombreCliente: 'Yosiel López',
        ),
      ));
      expect(await _esperarTexto(tester, 'No se pudo cargar el plan'),
          isTrue,
          reason: 'la RPC cae (puerto muerto) y el editor cae '
              'a su estado de fallo, no a un formulario vacío '
              'guardable');
      expect(find.byTooltip('Guardar'), findsNothing,
          reason: 'con _falloCarga no hay guardado posible');
      expect(find.byType(TextField), findsNothing,
          reason: 'sin campos: no se puede teclear encima del '
              'plan que el servidor sí tiene');
      expect(find.textContaining('Reintentar'), findsOneWidget,
          reason: 'el fallo ofrece reintento');
      expect(tester.takeException(), isNull);
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold)))
          .hideCurrentSnackBar();
      await tester.pump(const Duration(seconds: 20));
    });
  });
}
