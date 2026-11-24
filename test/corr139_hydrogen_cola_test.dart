/// Gestión 1.39 · adjudicación Hydrogen (Cola):
///
/// H2-03 (CONFIRMADO): faltaban en tiposOpDineroCola dos
/// tipos de dinero que el entrenador crea sin conexión —
/// 'venta_servicio' y 'saldar_fiado_suplemento' — y con
/// ellos un tercero de la misma familia, el reverso
/// 'revertir_venta_servicio': al no ser «de dinero» para
/// la Cola, un entrenador podía descartarlos sin permiso
/// del dueño (puedeCancelarOpCola) y, si los descartaba
/// el dueño, no pasaban por el diálogo con nota ni
/// dejaban constancia en descartes_dinero_cola (G15-01).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/cola.dart';

void main() {
  group('H2-03 · tipos de dinero de la Cola', () {
    test('venta de servicio y saldo de fiado SON dinero', () {
      expect(esOpDineroCola('venta_servicio'), isTrue);
      expect(esOpDineroCola('saldar_fiado_suplemento'), isTrue);
      expect(esOpDineroCola('revertir_venta_servicio'), isTrue,
          reason: 'el reverso deshace una venta: descartarlo '
              'en silencio deja la venta viva');
    });

    test('un no-dueño NO puede cancelarlas; el dueño sí '
        '(con nota y registro, vía _cancelar)', () {
      for (final tipo in [
        'venta_servicio',
        'saldar_fiado_suplemento',
        'revertir_venta_servicio',
      ]) {
        expect(puedeCancelarOpCola(esDueno: false, tipo: tipo),
            isFalse,
            reason: '$tipo es dinero: solo el dueño descarta');
        expect(puedeCancelarOpCola(esDueno: true, tipo: tipo),
            isTrue);
      }
    });

    test('lo que no es dinero no cambia de régimen', () {
      expect(esOpDineroCola('editar_cliente'), isFalse);
      expect(
          puedeCancelarOpCola(esDueno: false, tipo: 'editar_cliente'),
          isTrue);
      // Y los de dinero de siempre siguen dentro.
      expect(esOpDineroCola('venta_suplemento'), isTrue);
      expect(esOpDineroCola('pago_mensual'), isTrue);
    });
  });
}
