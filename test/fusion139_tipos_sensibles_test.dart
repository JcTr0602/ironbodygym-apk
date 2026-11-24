/// Test 1.39 (fusión · hueco adyacente de Hydrogen
/// H2-03) — Auditoría no debe tener el hueco que H2-03
/// cerró en la Cola.
///
/// H2-03 metió `venta_servicio`, `saldar_fiado_suplemento`
/// y `revertir_venta_servicio` en `tiposOpDineroCola` (un
/// entrenador podía descartarlas sin permiso y sin
/// constancia). La adjudicación H1+H2 anotó el MISMO hueco
/// en `tiposOpSensibles` de Auditoría — el conjunto que
/// decide qué ops son «alerta» para el dueño y qué se
/// lista en el detalle por persona — y lo dejó para el
/// cierre de versión. Este es ese cierre: las tres son
/// dinero y deben ser sensibles también en Auditoría.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/auditoria.dart';
import 'package:ironbody_gym/ui/cola.dart';

void main() {
  group('tiposOpSensibles cierra el hueco de H2-03', () {
    for (final tipo in [
      'venta_servicio',
      'saldar_fiado_suplemento',
      'revertir_venta_servicio',
    ]) {
      test('$tipo es sensible en Auditoría (como ya lo es '
          'en la Cola)', () {
        expect(tiposOpDineroCola.contains(tipo), isTrue,
            reason: 'precondición: H2-03 ya lo metió en la '
                'Cola');
        expect(tiposOpSensibles.contains(tipo), isTrue,
            reason: '$tipo mueve dinero: Auditoría debe '
                'contarlo como sensible');
      });

      test('una op aplicada de $tipo es alerta para el '
          'dueño', () {
        expect(
            esOpAlerta({'tipo': tipo, 'estado': 'aplicada'}),
            isTrue,
            reason: 'sin ser sensible, una $tipo aplicada '
                'pasaba por Auditoría sin marcarse alerta');
      });
    }

    test('lo que no es dinero no se vuelve sensible', () {
      expect(tiposOpSensibles.contains('editar_cliente'),
          isFalse);
      expect(
          esOpAlerta(
              {'tipo': 'editar_cliente', 'estado': 'aplicada'}),
          isFalse);
    });
  });
}
