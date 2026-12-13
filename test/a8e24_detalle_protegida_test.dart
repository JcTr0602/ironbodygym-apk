// 1.50 A8e-24 (ADJ-150-10): evidencia de cierre MUERTA —
// el detalle ya bloquea en su entrada con el mismo
// criterio de la fila (DIN2-4-22 c) y el recibo con
// teléfono solo es alcanzable por el dueño y sin venta
// protegida: la vía de exposición no existe para el
// no-dueño. Este test fija el criterio que lo sostiene.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/historial_ventas.dart';

void main() {
  test('marca de protegido EN LA VENTA (sin ficha) protege '
      'para el no-dueño', () {
    final v = {'cliente_id': 7, 'protegido': 1};
    expect(ventaHistorialProtegida(v, const {}, esDueno: false),
        isTrue);
    // El dueño no tiene vista protegida.
    expect(ventaHistorialProtegida(v, const {}, esDueno: true),
        isFalse);
  });

  test('cliente ausente del mapa: fail-closed para el '
      'no-dueño', () {
    final v = {'cliente_id': 7};
    expect(ventaHistorialProtegida(v, const {}, esDueno: false),
        isTrue);
  });
}
