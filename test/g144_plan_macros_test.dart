// 1.44 (PLAN-MACROS): los 4 macros estructurados del
// plan nutricional — parseo de campos, lectura desde la
// respuesta del servidor y parámetros de guardado.

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/editor_plan_nutricional.dart';

void main() {
  group('parsearMacro', () {
    test('vacío es null (sin dato), nunca cero inventado', () {
      expect(parsearMacro('', 'kcal'), isNull);
      expect(parsearMacro('   ', 'kcal'), isNull);
    });
    test('enteros válidos pasan', () {
      expect(parsearMacro('2345', 'kcal'), 2345);
      expect(parsearMacro(' 116 ', 'proteína'), 116);
      // 20×20 T3 · S03-233: el 0 ya NO es un dato real
      // (antes un macro a cero se guardaba como valor).
      expect(() => parsearMacro('0', 'grasas'),
          throwsFormatException);
      // S03-233: el tope depende del campo — gramos a
      // 2000, no los 20000 de las kcal.
      expect(parsearMacro('2000', 'proteína'), 2000);
      expect(() => parsearMacro('2001', 'proteína'),
          throwsFormatException);
    });
    test('texto, decimales y negativos rebotan', () {
      expect(() => parsearMacro('abc', 'kcal'), throwsFormatException);
      expect(() => parsearMacro('12.5', 'kcal'), throwsFormatException);
      expect(() => parsearMacro('-3', 'kcal'), throwsFormatException);
      expect(() => parsearMacro('99999', 'kcal'), throwsFormatException);
    });
  });

  group('MacrosPlan', () {
    test('desdeMapa lee las 4 columnas y tolera ausentes', () {
      final m = MacrosPlan.desdeMapa({
        'kcal': 2345,
        'proteina_g': 116,
        'carbos_g': 260,
        'grasas_g': 78,
      });
      expect(m.kcal, 2345);
      expect(m.proteinaG, 116);
      expect(m.carbosG, 260);
      expect(m.grasasG, 78);
      expect(m.vacio, isFalse);
      expect(MacrosPlan.desdeMapa(const {}).vacio, isTrue);
      expect(
          MacrosPlan.desdeMapa(const {'kcal': null}).vacio, isTrue);
    });

    test('aParams usa los nombres exactos de las RPC', () {
      const m =
          MacrosPlan(kcal: 2000, proteinaG: 100, carbosG: 200, grasasG: 70);
      expect(m.aParams(), {
        'p_kcal': 2000,
        'p_proteina_g': 100,
        'p_carbohidratos_g': 200,
        'p_grasas_g': 70,
      });
    });

    test('igualdad por valor (detección de cambios)', () {
      expect(const MacrosPlan(kcal: 1), const MacrosPlan(kcal: 1));
      expect(const MacrosPlan(kcal: 1) == const MacrosPlan(kcal: 2),
          isFalse);
    });
  });

  group('contrato con el servidor', () {
    test('paramsGuardarPlanInvitado lleva los macros', () {
      final p = paramsGuardarPlanInvitado(
        invitadoId: 'x',
        objetivo: 'Bajar de peso',
        contenido: 'DESAYUNO\n...',
        macros: const MacrosPlan(kcal: 1800, proteinaG: 120),
      );
      expect(p['p_kcal'], 1800);
      expect(p['p_proteina_g'], 120);
      expect(p['p_carbohidratos_g'], isNull);
      expect(p['p_detalle'], {'contenido': 'DESAYUNO\n...'});
    });

    test('interpretarObtenerPlanInvitado lee los macros', () {
      final c = interpretarObtenerPlanInvitado({
        'existe': true,
        'objetivo': 'Ganar masa',
        'detalle': {'contenido': 'ALMUERZO\n...'},
        'kcal': 2800,
        'proteina_g': 150,
        'carbos_g': 320,
        'grasas_g': 90,
      });
      expect(c, isA<CargaPlanInvitadoConPlan>());
      final plan = c as CargaPlanInvitadoConPlan;
      expect(plan.macros.kcal, 2800);
      expect(plan.macros.grasasG, 90);
    });
  });
}
