/// Argón M4A-09 (adjudicado, BAJA): el tipo
/// `anular_entrega_efectivo` existe y es válido en el
/// servidor (doble fuente viva coincidente: el CHECK del
/// puente y el CHECK vivo de Supabase, verificado el
/// 2026-11-24) y la app lo encola desde la 1.37 (H4-B1),
/// pero faltaba en kTiposOperacion: la cola y el
/// historial lo enseñaban como «Operación sin etiquetar».
/// La corrección es SOLO la etiqueta en la app; el
/// servidor no se toca.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/tipos_operacion.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('M4A-09: anular_entrega_efectivo tiene etiqueta '
      'propia en el registro', () {
    expect(kTiposOperacion.containsKey('anular_entrega_efectivo'),
        isTrue,
        reason: 'el tipo vive en el servidor y la app lo '
            'encola: debe estar en el registro');
    expect(describirTipoOp('anular_entrega_efectivo'),
        'Anulación de entrega de efectivo',
        reason: 'sin la entrada, describirTipoOp caía al '
            '«Operación sin etiquetar» de H-B2');
    expect(etiquetaCortaTipoOp('anular_entrega_efectivo'),
        'Anulación de entrega de efectivo');
  });
}
