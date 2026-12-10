/// Gestión 1.48 · F3B-10 — Pomo: el precio se ve antes
/// de tocar; cuadre como mini-héroe.
///
/// Contrato nuevo (ADJ_F3_AREA §2): cada acción de pomo
/// enseña su precio por dosis en la propia tarjeta grande
/// (en la pantalla: «X CUP por dosis» / «por pomo» en el
/// subtexto de cada AccionVenta) y el cuadre de la vista
/// visible manda como mini-héroe, con Servicios/Agua (y
/// Casa) solo si son > 0. Los puros que lo gobiernan
/// viven en lib/ui/servicios.dart. Sin ampliar
/// visibilidad por rol: el pomo sigue ciego para el
/// entrenador (eso lo blindan las suites de siempre).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/servicios.dart';

void main() {
  group('F3B-10 · partes visibles del cuadre', () {
    test('cada parte solo nace si es > 0', () {
      expect(
          partesVisiblesCuadre(dosis: 3, agua: 0, casa: 0),
          (servicios: true, agua: false, casa: false));
      expect(
          partesVisiblesCuadre(dosis: 0, agua: 2, casa: 0),
          (servicios: false, agua: true, casa: false));
      expect(
          partesVisiblesCuadre(dosis: 0, agua: 0, casa: 1),
          (servicios: false, agua: false, casa: true));
      expect(
          partesVisiblesCuadre(dosis: 0, agua: 0, casa: 0),
          (servicios: false, agua: false, casa: false),
          reason: 'sin partes, la fila del conteo no nace');
    });
  });

  group('F3B-10 · total héroe del cuadre', () {
    test('suma efectivo + transferencia de la vista', () {
      expect(
          totalHeroeCuadre(
              {'efectivo': 1200, 'transferencia': 800}),
          2000);
      expect(
          totalHeroeCuadre(
              {'efectivo': 0, 'transferencia': 0}),
          0);
    });

    test('tolera claves ausentes o no numéricas como 0', () {
      expect(totalHeroeCuadre(const {}), 0);
      expect(totalHeroeCuadre({'efectivo': 500}), 500);
    });
  });
}
