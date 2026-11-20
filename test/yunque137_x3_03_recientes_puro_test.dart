/// Yunque Exhaustivo 1.37 · X3-03 (MEDIA): el predicado puro
/// de pintura de recientes de cliente de la lupa
/// (`recientesClientesVisiblesLupa`), hermano de
/// `recientesFuncionesLupa` (C-2 de la 1.35):
///
/// - no-dueño: el reciente de un protegido NO es visible
///   (mismo criterio que los resultados de búsqueda);
/// - dueño: sin cambio, todo reciente existente es visible;
/// - ids que ya no están en el espejo: fuera (la poda de
///   siempre);
/// - las entradas que no son de cliente no son asunto de
///   esta función.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/lupa_universal.dart';

void main() {
  final clientes = <Map<String, dynamic>>[
    {'id': 88, 'nombre': 'Protegido', 'protegido': 1},
    {'id': 89, 'nombre': 'Normal'},
  ];
  const recientes = ['cliente:88', 'cliente:89', 'cliente:99', 'arqueo'];

  test('X3-03: no-dueño no ve el reciente del protegido', () {
    final r = recientesClientesVisiblesLupa(recientes, clientes,
        esDueno: false);
    expect(r, ['cliente:89'],
        reason: 'protegido fuera, inexistente fuera, función '
            'fuera (no es de cliente)');
  });

  test('X3-03: dueño ve sus recientes sin cambio', () {
    final r = recientesClientesVisiblesLupa(recientes, clientes,
        esDueno: true);
    expect(r, ['cliente:88', 'cliente:89']);
  });
}
