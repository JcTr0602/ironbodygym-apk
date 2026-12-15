/// 1.51 — ANEXO 41 decisiones (palabra de Jc 2026-12-15,
/// «Toma las decisiones recomendadas»), puntos de UI:
///
/// - Nº 3 (B2a-10): pestañas de la ficha «Cliente y pagos»
///   / «Medidas y fotos» (presencia del nombre nuevo y
///   ausencia del viejo en la superficie; el reparto de
///   secciones ya era de ca7d2707).
/// - Nº 13 (B8b-08): «Turnos de hoy» → «Todos los turnos»
///   en su puerta del Mostrador y en el título del Hub.
/// - Nº 23 (B5b-16, resto): la etiqueta de Tema en Ajustes
///   dice «Sol» SOLO con el Modo Sol encendido.
/// - Nº 26 (B6c-02): suelo de escala por rol operativo —
///   el texto operativo (base ≥ 12) nunca rinde bajo
///   12 px efectivos; el microtexto y el suelo global
///   (0,85, Yunque 2.34) no se tocan.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/theme.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  group('Nº 3 (B2a-10): pestañas de la ficha renombradas', () {
    final ficha = File('lib/ui/ficha.dart').readAsStringSync();

    test('la pestaña 0 se llama «Cliente y pagos»', () {
      expect(ficha, contains("pestana(0, 'Cliente y pagos'"));
      expect(ficha, isNot(contains("pestana(0, 'El cliente'")));
    });

    test('la pestaña 1 se llama «Medidas y fotos»', () {
      expect(ficha, contains("pestana(1, 'Medidas y fotos'"));
      expect(ficha, isNot(contains("pestana(1, 'Progreso'")));
    });

    test('la salida de la pestaña vacía nombra el nombre nuevo', () {
      expect(ficha, contains("'Ir a «Cliente y pagos»'"));
      expect(ficha, isNot(contains("'Ir a «El cliente»'")));
    });
  });

  group('Nº 13 (B8b-08): «Todos los turnos»', () {
    test('la puerta del Mostrador lleva el nombre nuevo', () {
      final home = File('lib/ui/home.dart').readAsStringSync();
      expect(home, contains("etiqueta: 'Todos los turnos'"));
      expect(home, isNot(contains("etiqueta: 'Turnos de hoy'")));
    });

    test('el Hub de turnos se titula igual que su puerta', () {
      final hub = File('lib/ui/hub_turnos.dart').readAsStringSync();
      expect(hub, contains("'Todos los turnos',"));
      expect(hub, isNot(contains("'Turnos de hoy',")));
    });
  });

  group('Nº 23 (B5b-16 resto): la etiqueta de Tema sigue al Sol', () {
    test('con Modo Sol encendido, la etiqueta dice «Sol»', () {
      for (final guardado in ['claro', 'oscuro', 'sistema']) {
        expect(
          etiquetaTemaAjustes(
              temaGuardado: guardado, modoSolActivo: true),
          'Sol',
          reason: 'guardado=$guardado con Sol debe decir «Sol»',
        );
      }
    });

    test('sin Modo Sol, la etiqueta es la del tema guardado', () {
      expect(
          etiquetaTemaAjustes(
              temaGuardado: 'claro', modoSolActivo: false),
          'Claro');
      expect(
          etiquetaTemaAjustes(
              temaGuardado: 'oscuro', modoSolActivo: false),
          'Oscuro');
      expect(
          etiquetaTemaAjustes(
              temaGuardado: 'sistema', modoSolActivo: false),
          'Según el sistema');
    });

    test('Ajustes resuelve su etiqueta con la función pura', () {
      final ajustes = File('lib/ui/ajustes.dart').readAsStringSync();
      expect(ajustes, contains('etiquetaTemaAjustes('));
      expect(ajustes, contains('ThemeController.modoSol.value'));
    });
  });

  group('Nº 26 (B6c-02): suelo de escala por rol operativo', () {
    const suelo = EscalaTextoOperativa(0.85);

    test('el rol operativo (base ≥ 12) nunca rinde bajo 12 px', () {
      // Etiqueta/metadato (12) a 0,85 rendían 10,2 px.
      expect(suelo.scale(12), 12);
      // Secundario (13) rendía 11,05 px.
      expect(suelo.scale(13), 12);
      // Cuerpo (14) rendía 11,9 px.
      expect(suelo.scale(14), 12);
    });

    test('el microtexto conserva la letra pequeña elegida', () {
      // Minuscula (11, microtexto no operativo): sin suelo.
      expect(suelo.scale(11), closeTo(9.35, 0.001));
      expect(suelo.scale(10), closeTo(8.5, 0.001));
    });

    test('los roles grandes escalan como siempre', () {
      expect(suelo.scale(32), closeTo(27.2, 0.001));
      expect(const EscalaTextoOperativa(1.3).scale(14),
          closeTo(18.2, 0.001));
      expect(const EscalaTextoOperativa(1.0).scale(12), 12);
    });

    test('el suelo global (0,85) y el techo (1,45) no se tocan', () {
      expect(escalaTextoEfectiva(0.85, 1.0), 0.85);
      expect(escalaTextoEfectiva(0.5, 1.0), 0.85);
      expect(escalaTextoEfectiva(1.3, 1.3), 1.45);
      expect(escalaTextoEfectiva(1.0, 1.0), 1.0);
    });
  });
}
