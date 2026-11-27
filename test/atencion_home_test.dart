/// Tests v1.8.0 (Frente 8) — SenalAtencion: la señal de «personas
/// esperando» del dueño en Home.
///
/// Agregación pura sobre los conteos que Home trae en segundo
/// pase desde la misma RPC del Panel (reportes App Plus
/// pendientes). 1.40 (conversión automática): la fuente de
/// solicitudes de inscripción de invitados murió — inscribir
/// ya enlaza la cuenta solo — y la señal quedó solo con el
/// Plus. Contrato: la señal solo se pinta si hay alguien
/// esperando; un conteo negativo (no debería existir) se
/// trata como 0 y nunca resta.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/home.dart';

void main() {
  group('SenalAtencion', () {
    test('sin nadie esperando: total 0 y señal oculta', () {
      const s = SenalAtencion();
      expect(s.total, 0);
      expect(s.visible, isFalse);
    });

    test('los reportes Plus mandan el total', () {
      const s = SenalAtencion(reportesPlus: 3);
      expect(s.total, 3);
      expect(s.visible, isTrue);
    });

    test('con un solo reporte la señal ya se muestra', () {
      expect(const SenalAtencion(reportesPlus: 1).visible, isTrue);
    });

    test('conteos negativos se tratan como 0 (nunca restan)', () {
      const s = SenalAtencion(reportesPlus: 1);
      expect(s.total, 1);
      expect(s.visible, isTrue);
      const z = SenalAtencion(reportesPlus: -1);
      expect(z.total, 0);
      expect(z.visible, isFalse);
    });
  });
}
