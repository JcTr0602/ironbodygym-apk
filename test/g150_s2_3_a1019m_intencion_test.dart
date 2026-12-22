// 1.50 S2-3 (A10-19·m): sin verificación disponible no
// hay concesión definitiva — queda una intención
// pendiente VISIBLE que se resuelve al verificar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-19·m · intención pendiente visible y verificable', () {
    final src =
        File('lib/ui/panel_premios_clientes.dart').readAsStringSync();
    expect(src.contains('_intencionesPendientes'), isTrue);
    expect(src.contains("'sin_confirmar': true"), isTrue);
    expect(src.contains('_verificarIntencionPendiente'), isTrue);
    expect(src.contains('Concesión pendiente de verificar'), isTrue);
    expect(src.contains('Verificar ahora'), isTrue);
  });
}
