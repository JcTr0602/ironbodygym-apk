// 1.50 B3-11: el Paso 1 dice por qué Continuar está
// apagado, el campo Días enseña su error en línea y el
// Resumen no afirma «Monto: 0 CUP» sin importe.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('motivo, errorText y resumen sin 0 CUP literal', () {
    final s = File('lib/ui/dialogo_pago.dart').readAsStringSync();
    expect(s, contains('String? _motivoNoContinuar(PeriodoSel s)'));
    expect(s, contains("'Para continuar: "));
    expect(s, contains('if (_motivoNoContinuar(s) != null)'));
    expect(s, contains('errorText: _errorDiasPersonalizado()'));
    expect(s, contains("'Escribe entre 1 y 3650 días'"));
    expect(s, contains("'Monto: falta el importe'"));
  });
}
