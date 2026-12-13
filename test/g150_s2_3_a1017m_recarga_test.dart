// 1.50 S2-3 (A10-17·m): las recargas del detalle de
// Premios usan contador propio «gana la última petición».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-17·m · última recarga gana', () {
    final src =
        File('lib/ui/panel_premios_clientes.dart').readAsStringSync();
    expect(src.contains('int _genRecargaDetalle = 0;'), isTrue);
    expect(src.contains('final genRecarga = ++_genRecargaDetalle;'), isTrue);
    expect(src.contains('genRecarga == _genRecargaDetalle'), isTrue);
  });
}
