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

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/editor_plan_nutricional.dart';

String _src(String p) => File(p).readAsStringSync();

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
      expect(p.keys.toSet(),
          {'p_invitado_id', 'p_objetivo', 'p_detalle'});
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
}
