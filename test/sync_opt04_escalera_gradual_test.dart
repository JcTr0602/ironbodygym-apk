/// Gestión 1.51 · SYNC-OPT-04 — `EscaleraPaginas.fallo()` baja
/// UN escalón (500→250→100→100) en vez de caer al piso.
///
/// Pliego: PASADA_EMBER_151.md (SYNC-OPT-04, VIVA) + tabla de
/// 13 pasos del pase D (pasada_151/salida_D_push.md). El paso 5
/// (500 −fallo→ 250) es la fijación que distingue la pieza del
/// comportamiento anterior (caída directa a 100); los pasos
/// 8–9 fijan que la subida (`exito`) no se tocó: solo sube con
/// bytes ≥ 8000 y ms < 3000.
///
/// Test unitario puro: sin motor, sin red, sin BD.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';

void main() {
  group('SYNC-OPT-04 · EscaleraPaginas gradual (tabla de 13 pasos)', () {
    test('la escalera sigue la tabla paso a paso', () {
      final e = EscaleraPaginas();
      // 1 · estado inicial
      expect(e.limite, 100, reason: 'paso 1: inicial');
      // 2 · éxito calificado: sube un escalón
      e.exito(8000, 2999);
      expect(e.limite, 250, reason: 'paso 2');
      // 3 · otro éxito calificado: al máximo
      e.exito(8000, 2999);
      expect(e.limite, 500, reason: 'paso 3');
      // 4 · en el máximo se queda
      e.exito(8000, 2999);
      expect(e.limite, 500, reason: 'paso 4');
      // 5 · LA FIJACIÓN: un fallo suelto (429) baja UN escalón
      e.fallo();
      expect(e.limite, 250,
          reason: 'paso 5: fallo() baja un escalón, no al piso');
      // 6 · segundo fallo (timeout): al piso
      e.fallo();
      expect(e.limite, 100, reason: 'paso 6');
      // 7 · fallo repetido en el piso: se queda
      e.fallo();
      expect(e.limite, 100, reason: 'paso 7');
      // 8 · éxito NO calificado por bytes (7999): no sube
      e.exito(7999, 100);
      expect(e.limite, 100, reason: 'paso 8: la subida no se tocó');
      // 9 · éxito NO calificado por tiempo (3000 ms): no sube
      e.exito(8000, 3000);
      expect(e.limite, 100, reason: 'paso 9: la subida no se tocó');
      // 10 · éxito calificado: sube
      e.exito(8000, 2999);
      expect(e.limite, 250, reason: 'paso 10');
      // 11 · fallo desde el intermedio: al piso
      e.fallo();
      expect(e.limite, 100, reason: 'paso 11');
      // 12–13 · recuperación por éxitos, un escalón cada vez
      e.exito(8000, 2999);
      expect(e.limite, 250, reason: 'paso 12');
      e.exito(8000, 2999);
      expect(e.limite, 500, reason: 'paso 13');
    });
  });
}
