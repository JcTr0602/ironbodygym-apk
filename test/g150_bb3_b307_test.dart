// 1.50 B3-07: la pregunta de cliente vencido vive EN el
// Paso 1 como elección en línea; los dos modales no
// descartables (antes del paso y al cambiar la fecha)
// desaparecen del flujo de cobro.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sin AlertDialog de vencido y con pregunta en línea', () {
    final s = File('lib/ui/dialogo_pago.dart').readAsStringSync();
    expect(s, isNot(contains("title: const Text('Cliente vencido')")));
    expect(s, isNot(contains('barrierDismissible: false')));
    expect(s, contains('Widget _preguntaVencido(PeriodoSel s)'));
    expect(s, contains('bool get _preguntaPendiente'));
    expect(s, contains('if (_vencidoAhora) _preguntaVencido(s),'));
    // Continuar espera la respuesta.
    expect(s, contains('(valido(s) && !_preguntaPendiente)'));
    // La función pura de recálculo se conserva (su test vive).
    expect(s, contains('recalcularBaseAlCambiarFecha'));
  });
}
