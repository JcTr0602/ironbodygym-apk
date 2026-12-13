// 1.50 A6d-30: grupos y palabras de estado de planes IA.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/planes_pendientes.dart';

void main() {
  test('fallo/descartado/aprobado salen de «Sin borrador todavía»', () {
    expect(grupoPlanPorEstado('fallo'), 'La IA no pudo armar el borrador');
    expect(grupoPlanPorEstado('descartado'), 'Borrador descartado');
    expect(grupoPlanPorEstado('aprobado'), 'Plan ya aprobado');
  });
  test('«Sin borrador» solo para sin borrador o desconocido', () {
    expect(grupoPlanPorEstado(null), 'Sin borrador todavía');
    expect(grupoPlanPorEstado('estado_raro'), 'Sin borrador todavía');
    expect(grupoPlanPorEstado('listo'), 'Borrador listo para revisar');
    expect(grupoPlanPorEstado('pedido'), 'Esperando a la IA');
    expect(grupoPlanPorEstado('armando'), 'Esperando a la IA');
  });
  test('las palabras nunca son el código crudo', () {
    expect(estadoPlanEnPalabras('fallo'),
        'La IA no pudo armar el borrador');
    expect(estadoPlanEnPalabras('aprobado'), 'Plan ya aprobado');
    expect(estadoPlanEnPalabras('descartado'), 'Borrador descartado');
  });
}
