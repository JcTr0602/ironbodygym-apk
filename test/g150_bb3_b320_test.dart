// 1.50 B3-20: la op de pago diario nace retenida 15 s
// (retenerHastaIso) y con el empuje programado al vencer
// la retención — el Deshacer del snack ya no compite
// contra un push inmediato.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('_guardarOp encola con retención de 15 s', () {
    final s = File('lib/ui/pago_diario.dart').readAsStringSync();
    final i = s.indexOf("tipo: 'pago_diario',");
    final tramo = s.substring(i - 500, i + 900);
    expect(tramo, contains('retenerHastaIso:'));
    expect(tramo, contains('Duration(seconds: 15)'));
    expect(s, contains('programarEmpujeAlVencerRetencion()'));
  });
}
